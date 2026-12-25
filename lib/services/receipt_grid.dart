import 'receipt_layout.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تصميم الوصل» v4 «الشبكة» في التطبيق (٢ نوفمبر — المالك: «اريد شي احترافي بحيث الوكيل سحب وتحريك يصمم الوصل وخط سمه
/// ولونه كل متغير وعنوانه» ثمّ «الطباعه… عممها ع الكل»). التصميم يُصنع في الموقع (`/print-templates/designer`) ويُحفظ في
/// `design.layout` = `{v:4, grid:{rows:[{cells:[…]}]}, currency}`؛ هنا قراءته وقيمه — نسخةٌ حرفيّة من
/// `client-v2/src/lib/receipt-grid.ts` (gridVars · gridFill · amountWords · الحدود)، والرسم PDF في `receipt_pdf_grid.dart`.
/// نقيّ: لا ساعة ولا شبكة؛ ما لا يُفهم افتراضيّ (لا رمي).

const List<int> gridPt = [6, 7, 8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28];
const List<String> gridWeights = ['400', '700', '800'];
const List<String> gridBoxes = ['none', 'solid', 'dashed', 'dotted'];
const List<String> gridAligns = ['right', 'center', 'left'];
const List<String> gridCellTypes = ['field', 'text', 'logo', 'qr', 'line', 'space'];

/// = الخادم LIMITS4 والموقع GRID_LIMITS.
abstract final class GridLimits {
  static const int wMin = 1;
  static const int wMax = 12;
  static const double sizeMin = 6;
  static const double sizeMax = 50;
  static const double gapMax = 10;
  static const double spaceMax = 20;
  static const double radiusMax = 3;
  static const double padMax = 3;
  static const double thickMin = 0.5;
  static const double thickMax = 2;
}

const List<String> _moneyKinds = ['activation', 'extension', 'payment'];

/// متغيّرات الشبكة: متغيّرات الوصل المعتادة + التاريخ والوقت، من أصل، المتبقّي، المبلغ كتابةً.
List<ReceiptVarDef> get gridVariables => _gridVariablesTl.value;
final _gridVariablesTl = TlMemo<List<ReceiptVarDef>>(() => [
  ...receiptVariables,
  ReceiptVarDef('datetime', tl('التاريخ والوقت'), receiptKinds, 'receipt'),
  ReceiptVarDef('total_amount', tl('من أصل (المبلغ الكلّي)'), _moneyKinds, 'money'),
  ReceiptVarDef('remaining_amount', tl('المتبقّي'), _moneyKinds, 'money'),
  ReceiptVarDef('amount_words', tl('المبلغ المستلم كتابةً'), _moneyKinds, 'money'),
]);
final Set<String> _gridVarIds = {for (final v in gridVariables) v.id};

String gridVarLabel(String? id) {
  for (final v in gridVariables) {
    if (v.id == id) return v.label;
  }
  return id ?? '';
}

final RegExp _hex = RegExp(r'^#[0-9a-fA-F]{6}$');
num? _n(Object? v) => v is num && v.isFinite ? v : null;
String? _s(Object? v) => v is String ? v : null;

/// نمط خانة/عنوان — كلّ مفتاحٍ اختياريّ (الغائب ⇒ الافتراضيّ).
class GridStyle {
  const GridStyle({this.font, this.pt, this.weight, this.color, this.bg, this.box, this.radius, this.pad, this.align});
  final String? font;
  final num? pt;
  final String? weight;
  final String? color;
  final String? bg;
  final String? box;
  final num? radius;
  final num? pad;
  final String? align;

  static GridStyle? from(Object? raw) {
    if (raw is! Map) return null;
    return GridStyle(
      font: _s(raw['font']),
      pt: _n(raw['pt']),
      weight: _s(raw['weight']),
      color: _s(raw['color']),
      bg: _s(raw['bg']),
      box: _s(raw['box']),
      radius: _n(raw['radius']),
      pad: _n(raw['pad']),
      align: _s(raw['align']),
    );
  }
}

/// النمط بعد الافتراضيّ (= styleDecls في الموقع).
class GridResolvedStyle {
  const GridResolvedStyle({
    required this.pt,
    required this.weight,
    required this.color,
    required this.align,
    this.bg,
    this.box,
    this.radiusMm = 0,
    this.padMm = 0,
  });
  final double pt;
  final String weight;
  final String color;
  final String align;
  final String? bg;

  /// solid · dashed · dotted — null = بلا إطار.
  final String? box;
  final double radiusMm;

  /// الحشوة الأفقيّة بالملّيمتر (العموديّة × ٠٫٦).
  final double padMm;

  bool get bold => weight != '400';

  static GridResolvedStyle of(GridStyle? s, GridResolvedStyle def) {
    final pt = s?.pt != null && gridPt.contains(s!.pt) ? s.pt!.toDouble() : def.pt;
    final weight = s?.weight != null && gridWeights.contains(s!.weight) ? s.weight! : def.weight;
    final color = s?.color != null && _hex.hasMatch(s!.color!) ? s.color! : def.color;
    final align = s?.align != null && gridAligns.contains(s!.align) ? s.align! : def.align;
    final bg = s?.bg != null && _hex.hasMatch(s!.bg!) ? s.bg : null;
    final box = s?.box != null && s!.box != 'none' && gridBoxes.contains(s.box) ? s.box : null;
    final radius = s?.radius != null && s!.radius! > 0 ? s.radius!.toDouble() : 0.0;
    final pad = s?.pad != null ? s!.pad!.toDouble() : (box != null ? 0.8 : (bg != null ? 1.0 : 0.0));
    return GridResolvedStyle(pt: pt, weight: weight, color: color, align: align, bg: bg, box: box, radiusMm: radius, padMm: pad);
  }
}

/// افتراضيّات القيمة والعنوان والنصّ (= gridDefaults): لون النصّ من مفاتيح v1.
({GridResolvedStyle value, GridResolvedStyle label, GridResolvedStyle text}) gridDefaults(Map<String, dynamic>? design) {
  final tc = design?['text_color'];
  final color = tc is String && _hex.hasMatch(tc) ? tc : '#000000';
  return (
    value: GridResolvedStyle(pt: 11, weight: '700', color: color, align: 'center'),
    label: GridResolvedStyle(pt: 10, weight: '700', color: color, align: 'right'),
    text: GridResolvedStyle(pt: 11, weight: '700', color: color, align: 'center'),
  );
}

class GridCell {
  const GridCell({
    required this.type,
    this.w = 1,
    this.varId,
    this.label,
    this.labelPos = 'start',
    this.text,
    this.sizeMm,
    this.line = 'solid',
    this.thick,
    this.h,
    this.style,
    this.labelStyle,
  });
  final String type;
  final int w;
  final String? varId;

  /// null ⇒ اسم المتغيّر.
  final String? label;

  /// start · top · none.
  final String labelPos;
  final String? text;
  final num? sizeMm;
  final String line;
  final num? thick;
  final num? h;
  final GridStyle? style;
  final GridStyle? labelStyle;

  static GridCell? from(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type'];
    if (type is! String || !gridCellTypes.contains(type)) return null;
    final w = _n(raw['w']);
    final pos = raw['label_pos'];
    final line = raw['line'];
    return GridCell(
      type: type,
      w: w == null ? 1 : w.round().clamp(GridLimits.wMin, GridLimits.wMax),
      varId: _s(raw['var']),
      label: _s(raw['label']),
      labelPos: pos is String && const ['start', 'top', 'none'].contains(pos) ? pos : 'start',
      text: _s(raw['text']),
      sizeMm: _n(raw['size_mm']),
      line: line is String && const ['solid', 'dashed', 'dotted'].contains(line) ? line : 'solid',
      thick: _n(raw['thick']),
      h: _n(raw['h']),
      style: GridStyle.from(raw['style']),
      labelStyle: GridStyle.from(raw['label_style']),
    );
  }
}

class GridRow {
  const GridRow({required this.cells, this.gap, this.only = const []});
  final List<GridCell> cells;

  /// مسافةٌ قبل الصفّ بالملّيمتر (الغائب ⇒ ٠٫٨).
  final num? gap;

  /// يظهر في هذه الأنواع وحدها (الفارغ = كلّها).
  final List<String> only;

  static GridRow? from(Object? raw) {
    if (raw is! Map) return null;
    final cells = raw['cells'];
    final only = raw['only'];
    return GridRow(
      cells: cells is List ? cells.map(GridCell.from).whereType<GridCell>().toList() : const [],
      gap: _n(raw['gap']),
      only: only is List ? only.whereType<String>().toList() : const [],
    );
  }
}

class GridLayout {
  const GridLayout({required this.rows, this.currency});
  final List<GridRow> rows;
  final String? currency;

  /// `{v:4, grid:{rows:[…]}}` وحده (= isGridLayout في الموقع)؛ غيره null (يُطبع بطريقه القديم).
  static GridLayout? from(Object? raw) {
    if (raw is! Map || raw['v'] != 4) return null;
    final grid = raw['grid'];
    if (grid is! Map || grid['rows'] is! List) return null;
    return GridLayout(
      rows: (grid['rows'] as List).map(GridRow.from).whereType<GridRow>().toList(),
      currency: raw['currency'] is String ? raw['currency'] as String : null,
    );
  }
}

// ── التفقيط: «فقط خمسة وثلاثون ألف دينار عراقي لا غير» ──
List<String> get _ones => _onesTl.value;
final _onesTl = TlMemo(() => [
  '', tl('واحد'), tl('اثنان'), tl('ثلاثة'), tl('أربعة'), tl('خمسة'), tl('ستة'), tl('سبعة'), tl('ثمانية'), tl('تسعة'), tl('عشرة'), tl('أحد عشر'), tl('اثنا عشر'), //
  tl('ثلاثة عشر'), tl('أربعة عشر'), tl('خمسة عشر'), tl('ستة عشر'), tl('سبعة عشر'), tl('ثمانية عشر'), tl('تسعة عشر'),
]);
List<String> get _tens => _tensTl.value;
final _tensTl = TlMemo(() => ['', '', tl('عشرون'), tl('ثلاثون'), tl('أربعون'), tl('خمسون'), tl('ستون'), tl('سبعون'), tl('ثمانون'), tl('تسعون')]);
List<String> get _hundreds => _hundredsTl.value;
final _hundredsTl = TlMemo(() => ['', tl('مئة'), tl('مئتان'), tl('ثلاثمئة'), tl('أربعمئة'), tl('خمسمئة'), tl('ستمئة'), tl('سبعمئة'), tl('ثمانمئة'), tl('تسعمئة')]);
List<List<String>> get _scales => _scalesTl.value;
final _scalesTl = TlMemo(() => [
  ['', '', '', ''],
  [tl('ألف'), tl('ألفان'), tl('آلاف'), tl('ألف')],
  [tl('مليون'), tl('مليونان'), tl('ملايين'), tl('مليون')],
  [tl('مليار'), tl('ملياران'), tl('مليارات'), tl('مليار')],
]);

String _under1000(int n) {
  final h = n ~/ 100;
  final r = n % 100;
  final parts = <String>[];
  if (h > 0) parts.add(_hundreds[h]);
  if (r > 0) {
    if (r < 20) {
      parts.add(_ones[r]);
    } else {
      final t = r ~/ 10;
      final o = r % 10;
      parts.add(o > 0 ? tl('{0} و{1}', [_ones[o], _tens[t]]) : _tens[t]);
    }
  }
  return parts.join(tl(' و'));
}

String _groupWords(int n, int scale) {
  if (scale == 0) return _under1000(n);
  final s = _scales[scale];
  if (n == 1) return s[0];
  if (n == 2) return s[1];
  if (n >= 3 && n <= 10) return '${_under1000(n)} ${s[2]}';
  return '${_under1000(n)} ${s[3]}';
}

/// عددٌ صحيح ⇒ كلماتٌ عربيّة (حتى ٩٩٩ مليار): 35000 ⇒ «خمسة وثلاثون ألف».
String numberWords(num value) {
  var n = value.abs().round();
  if (n == 0) return tl('صفر');
  final groups = <String>[];
  var scale = 0;
  while (n > 0 && scale < _scales.length) {
    final g = n % 1000;
    if (g > 0) groups.insert(0, _groupWords(g, scale));
    n ~/= 1000;
    scale += 1;
  }
  return groups.join(tl(' و'));
}

/// المبلغ كتابةً بعملة الوصل: الدينار (أو بلا وحدة) ⇒ «دينار عراقي».
String amountWords(num value, [String currency = receiptDefaultCurrency]) {
  final c = currency.trim();
  final unit = c.isEmpty || RegExp(r'^(د\.?ع|دينار.*|IQD)$', caseSensitive: false).hasMatch(c) ? tl('دينار عراقي') : c;
  return tl('فقط {0} {1} لا غير', [numberWords(value), unit]);
}

String _money(num n, String currency) {
  final v = n.abs().round();
  final grouped = v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return currency.isEmpty ? grouped : '$grouped $currency';
}

/// المدفوع في هذا الوصل: الدفع ⇒ المبلغ · نقداً ⇒ المبلغ · جزئيّ ⇒ الجزء · آجل ⇒ ٠.
num? _paidOf(ReceiptInput input) {
  final amount = input.amount;
  if (input.kind == 'payment') return amount;
  if (input.paymentType == 'cash') return amount;
  if (input.paymentType == 'partial-cash') return input.partialAmount;
  if (input.paymentType == 'non-cash') return 0;
  return null;
}

/// قيم متغيّرات الشبكة (= gridVars في الموقع).
Map<String, String> gridVars(ReceiptInput input, [String currency = receiptDefaultCurrency]) {
  final out = Map<String, String>.from(receiptVars(input, currency));
  final kind = input.kind;
  final amount = input.amount;
  final paid = _paidOf(input);
  final nb = input.newBalance;
  num? total;
  num? remaining;
  if (kind == 'payment') {
    // الدين قبل الدفع = بعده − المدفوع − الخصم (سالبٌ = دين) — «تسديد بخصم»: من أصل 60,000 استلام 50,000 والمتبقّي 0 (الخصم 10,000)
    final disc = input.discount;
    final num off = disc != null && disc.isFinite && disc > 0 ? disc : 0;
    total = amount != null && nb != null ? (nb - amount - off < 0 ? (nb - amount - off).abs() : 0) : amount;
    remaining = nb != null ? (nb < 0 ? nb.abs() : 0) : null;
  } else if (kind == 'activation' || kind == 'extension') {
    // المتبقّي = ما على المشترك بعد العمليّة كلّه (دينه السابق + الباقي منها) حين يُعرف رصيده بعدها — لا الباقي من هذه العمليّة
    // وحدها (المالك ١٧ نوفمبر: «على يدين كان 20,000، وفعل جزء 20 بقى 15… المفروض الباقي عليه يظهر 35»). ومن أصل = المدفوع +
    // المتبقّي (فالحساب يصحّ على الوصل: استلام 20,000 من أصل 55,000 والمتبقّي 35,000). بلا رصيدٍ بعدها ⇒ كما كان.
    if (nb != null && paid != null) {
      remaining = nb < 0 ? nb.abs() : 0;
      total = paid + remaining;
    } else {
      total = amount;
      remaining = amount != null && paid != null ? (amount - paid < 0 ? 0 : amount - paid) : null;
    }
  }
  out['datetime'] = input.issuedText.trim();
  out['total_amount'] = total != null ? _money(total, currency) : '';
  out['remaining_amount'] = remaining != null ? _money(remaining, currency) : '';
  out['amount_words'] = paid != null && paid > 0 ? amountWords(paid, currency) : '';
  for (final v in gridVariables) {
    if (!v.kinds.contains(kind)) out[v.id] = '';
  }
  return out;
}

/// «الخصم» في وصل الشبكة (٨ ديسمبر — «تسديد بخصم»؛ = GRID_DISCOUNT_LABEL في الموقع).
String get gridDiscountLabel => tl('الخصم');

/// «زيادة الآجل» في وصل الشبكة (٩ ديسمبر — بند 35؛ = GRID_CREDIT_FEE_LABEL في الموقع): صفٌّ بطريقة الخصم في وصل التفعيل بالدين.
String get gridCreditFeeLabel => tl('زيادة الآجل');

/// «موعد التسديد» في وصل الشبكة (١٤ ديسمبر — بند 36): صفٌّ بالطريقة نفسها بعد «زيادة الآجل» (أو بعد المبلغ) في وصل التفعيل بموعد.
String get gridDueDateLabel => tl('موعد التسديد');

/// خانات المبلغ التي يلحقها سطر الخصم، وخانة التفقيط التي تبقى ملاصقةً لمبلغها.
const Set<String> _discountAnchors = {'paid_amount', 'amount'};
bool _isWordsRow(GridRow r) => r.cells.isNotEmpty && r.cells.every((c) => c.type == 'field' && c.varId == 'amount_words');
bool _isDiscountAnchor(GridCell c) => c.type == 'field' && c.varId != null && _discountAnchors.contains(c.varId);

/// صفوف الوصل كما تُطبع (= gridRowsFor في الموقع؛ بند العقد 34): المرئيّة لهذا النوع (only)، ومعها — لوصل التسديد بخصم — صفٌّ
/// «الخصم» لم يرسمه الوكيل: الشبكة لا تعرف متغيّراً للخصم، والمستلم وحده بلا خصمه لا يُقرأ. مكانه بعد أوّل صفٍّ فيه خانة المبلغ
/// المستلم أو المبلغ (وبعد صفّ التفقيط الملاصق له إن تلاه)، بنمط تلك الخانة وعرضٍ كامل؛ وبلا خانة مبلغٍ لا صفّ.
/// vars = متغيّرات الصفّ (الخصم يُرسم بخانة «المستلم» نفسها وقيمتها الخصم).
List<({GridRow row, Map<String, String> vars})> gridRowsFor(
    GridLayout l, ReceiptInput input, Map<String, String> vars, String currency) {
  final rows = [for (final r in l.rows) if (r.only.isEmpty || r.only.contains(input.kind)) r];
  final out = [for (final r in rows) (row: r, vars: vars)];
  final disc = input.discount;
  final fee = input.creditFee;
  final due = input.kind == 'activation' ? receiptDueDateText(input.dueDate) : null;
  // «زيادة الآجل» (بند 35) ثمّ «موعد التسديد» (بند 36): صفّا وصل التفعيل بالطريقة نفسها، بالترتيب (وصل التسديد بخصمه كما كان)
  final extras = <({String label, String value})>[
    if (input.kind == 'payment' && disc != null && disc.isFinite && disc > 0) (label: gridDiscountLabel, value: _money(disc, currency)),
    if (input.kind == 'activation' && fee != null && fee.isFinite && fee > 0) (label: gridCreditFeeLabel, value: _money(fee, currency)),
    if (due != null) (label: gridDueDateLabel, value: due),
  ];
  if (extras.isEmpty) return out;
  final at = rows.indexWhere((r) => r.cells.any(_isDiscountAnchor));
  if (at < 0) return out;
  final anchor = rows[at].cells.firstWhere(_isDiscountAnchor);
  var after = at;
  while (after + 1 < rows.length && _isWordsRow(rows[after + 1])) {
    after++;
  }
  var at2 = after + 1;
  for (final e in extras) {
    final cell = GridCell(
      type: 'field',
      varId: 'paid_amount',
      label: e.label,
      labelPos: anchor.labelPos == 'top' ? 'top' : 'start',
      style: anchor.style,
      labelStyle: anchor.labelStyle,
    );
    out.insert(at2++, (row: GridRow(cells: [cell]), vars: {...vars, 'paid_amount': e.value}));
  }
  return out;
}

/// يملأ {متغيّر}: المجهول يبقى حرفيّاً، والمعروف الفارغ ''، ثمّ تُطوى المسافات وتُحذف الأسطر الفارغة. hidden = النصّ فارغ،
/// أو فيه متغيّرٌ معروفٌ واحدٌ على الأقلّ وكلّها فارغة (لا يُطبع نصٌّ نصفه فراغ). (= gridFill في الموقع)
({String text, bool hidden}) gridFill(String text, Map<String, String> vars) {
  var known = 0;
  var filled = 0;
  final out = text.replaceAllMapped(RegExp(r'\{([a-z_]+)\}'), (m) {
    final name = m.group(1)!;
    if (!_gridVarIds.contains(name)) return m.group(0)!;
    known += 1;
    final v = vars[name] ?? '';
    if (v.isNotEmpty) filled += 1;
    return v;
  });
  final lines = out
      .split(RegExp(r'\r?\n'))
      .map((l) => l.replaceAll(RegExp(r'[ \t ]+'), ' ').trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final res = lines.join('\n');
  return (text: res, hidden: res.isEmpty || (known > 0 && filled == 0));
}

/// قيمة حقلٍ بمتغيّره (المجهول ⇒ '').
String gridValue(GridCell c, Map<String, String> vars) => c.varId != null && _gridVarIds.contains(c.varId) ? (vars[c.varId] ?? '') : '';
