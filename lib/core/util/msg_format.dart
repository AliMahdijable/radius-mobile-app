import 'package:flutter/foundation.dart';

/// «شكل المبالغ والتاريخ» (١٣ ديسمبر ٢٠٢٦ — المالك: «فورمات السعر … IQD او دينار عراقي، وتنسيق الوقت 3 صيغ … كل وكيل اعدادات
/// مستقلة»). الخادم يصوغ رسائل المشترك باختيار الوكيل (server/msgFormat.js)؛ وهذه نسخة التطبيق منه لما يخرج من التطبيق نفسه:
/// الواتساب اليدويّ (من واتساب الوكيل — لا يمرّ بالخادم) ومعاينته، و«نسخ المعلومات»، والوصل («دينار عراقي» وحدها).
///
///   المبلغ   iqd «45,000 IQD» (كما كان) · dinar «45,000 دينار عراقي» · da «45,000 د.ع» (١٥ ديسمبر — بمسافةٍ ضيّقة لا تنكسر)
///   التاريخ  ymd «2027/01/06 12:24 مساءً» · dmy «06/01/2027 12:24 مساءً» · words «الأربعاء 6 كانون الثاني 2027، 12:24 مساءً»
///
/// لم يختر (null) ⇒ النصّ كما هو حرفاً. متساوية القوى (مرّتان = مرّة): رسالةٌ صيغت هنا ثمّ أرسلها الخادم لا تتغيّر ثانيةً.
/// ⚠️ حرفاً كالخادم: `test/msg_format_contract_test.dart` يقارنها بنتائج server/msgFormat.js على المُدخلات نفسها.
@immutable
class MsgFormat {
  const MsgFormat({this.currency, this.date});

  /// 'iqd' | 'dinar' | 'da' | null (لم يختر).
  final String? currency;

  /// 'ymd' | 'dmy' | 'words' | null (لم يختر).
  final String? date;

  static const currencies = ['iqd', 'dinar', 'da'];
  static const dates = ['ymd', 'dmy', 'words'];

  bool get dinar => currency == 'dinar';

  static String? normCurrency(Object? v) {
    final s = (v ?? '').toString().trim().toLowerCase();
    return currencies.contains(s) ? s : null;
  }

  static String? normDate(Object? v) {
    final s = (v ?? '').toString().trim().toLowerCase();
    return dates.contains(s) ? s : null;
  }

  /// `msg_format` من ردّ الخادم ⇒ الاختيار، أو null حين لم يختر شيئاً (أو ردٌّ أقدم بلا الحقل).
  static MsgFormat? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final c = normCurrency(raw['currency']);
    final d = normDate(raw['date'] ?? raw['date_fmt']);
    return c == null && d == null ? null : MsgFormat(currency: c, date: d);
  }

  /// النصّ بصيغتَي الوكيل.
  String apply(String text) => formatMsgText(text, this);

  @override
  bool operator ==(Object other) => other is MsgFormat && other.currency == currency && other.date == date;

  @override
  int get hashCode => Object.hash(currency, date);

  @override
  String toString() => 'MsgFormat($currency, $date)';
}

const String kDinar = 'دينار عراقي';
const _weekdays = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
// الأشهر بأسمائها المتداولة بالعراق (السريانيّة) — كالخادم
const _months = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

// ── المبالغ ──
const _num = r'(-?\d[\d,]*(?:\.\d+)?)';
const _sp = r'[ \t ]*';
final _reNumDa = RegExp('$_num$_sp' r'د\.ع'); //                 «45,000 د.ع» (رسائل النظام)
final _reNumIqd = RegExp('$_num$_sp' r'IQD(?![A-Za-z])'); //      «45,000 IQD» (قيم القوالب)
final _reIqdNum = RegExp(r'(?<![A-Za-z])IQD' '$_sp$_num'); //     «IQD 45,000»
final _reIqdAlone = RegExp(r'(?<![A-Za-z])IQD(?![A-Za-z])');
final _reDaAlone = RegExp(r'د\.ع');
final _reIqdOrDa = RegExp(r'IQD|د\.ع');
// «دينار عراقي» ثمّ عملةٌ أخرى ملاصقة ⇒ مرّةً واحدة
final _reDup = RegExp('$kDinar(?:$_sp(?:$kDinar|دينار|IQD|' r'د\.ع' '|عراقي)' r'(?![\p{L}]))+', unicode: true);

/// النصّ بمبالغه «N دينار عراقي» (الأشكال الثلاثة، والرمز وحده بلا رقم).
String dinarText(String s) {
  if (s.isEmpty || !_reIqdOrDa.hasMatch(s)) return s;
  final out = s
      .replaceAllMapped(_reNumIqd, (m) => '${m[1]} $kDinar')
      .replaceAllMapped(_reNumDa, (m) => '${m[1]} $kDinar')
      .replaceAllMapped(_reIqdNum, (m) => '${m[1]} $kDinar')
      .replaceAll(_reIqdAlone, kDinar)
      .replaceAll(_reDaAlone, kDinar);
  return out.replaceAll(_reDup, kDinar);
}

/// «د.ع» (١٥ ديسمبر — المالك: «خلي يضيفون صنف ثالث د . ع كترميز للسعر»): «45,000 د.ع» وبين الرقم ورمزه مسافةٌ ضيّقة لا تنكسر
/// (U+202F) كالخادم حرفاً — لا ينفصلان آخر السطر، ولا تحوّلهما طبقة الإرسال بالخادم (server/iqdText) إلى «IQD N».
/// ⚠️ لا `iqdText` (lib/core/util/format.dart) بعد الصياغة: يطابق المسافة الضيّقة فيعيدها «IQD» — الصياغة آخر ما يمرّ به النصّ.
const String kDa = 'د.ع';
final String kNnbsp = String.fromCharCode(0x202F);
final String _daAfter = '$kNnbsp$kDa';
// «د.ع» ثمّ عملةٌ أخرى ملاصقة ⇒ مرّةً واحدة — والمسافة الضيّقة بينها أيضاً (كالخادم)
final _spDa = _sp.replaceFirst(']', '$kNnbsp]');
final _reDupDa = RegExp(r'د\.ع' '(?:$_spDa(?:$kDinar|دينار|IQD|' r'د\.ع' '|عراقي)' r'(?![\p{L}]))+', unicode: true);

/// النصّ بمبالغه «N د.ع» (الأشكال الثلاثة، و«IQD» وحده ⇒ «د.ع») — حرفاً كالخادم (daText في server/msgFormat.js).
String daText(String s) {
  if (s.isEmpty || !_reIqdOrDa.hasMatch(s)) return s;
  final out = s
      .replaceAllMapped(_reNumIqd, (m) => '${m[1]}$_daAfter')
      .replaceAllMapped(_reNumDa, (m) => '${m[1]}$_daAfter')
      .replaceAllMapped(_reIqdNum, (m) => '${m[1]}$_daAfter')
      .replaceAll(_reIqdAlone, kDa);
  return out.replaceAll(_reDupDa, kDa);
}

// ── التواريخ ──
// «2027/01/06» أو «2027-01-06» (سنة ٢٠xx، شهر ويوم صالحان)، ومعه الوقت إن تلاه، و«صباحاً/مساءً» إن كُتبت. لا جزءاً من رابطٍ أو رقمٍ أطول.
final _reDate = RegExp(
  r'(?<![\d/.])(20\d{2})([/-])(0[1-9]|1[0-2])\2(0[1-9]|[12]\d|3[01])(?:([ \t]+)(\d{1,2}:\d{2}(?::\d{2})?)(?:([ \t]*)(صباحاً|مساءً|صباحا|مساءا|ص|م)(?![\p{L}]))?)?(?![\d/])',
  unicode: true,
);

bool _validYmd(int y, int m, int d) {
  final t = DateTime.utc(y, m, d);
  return t.year == y && t.month == m && t.day == d;
}

String _datePart(int y, int m, int d, String fmt) {
  final mm = '$m'.padLeft(2, '0');
  final dd = '$d'.padLeft(2, '0');
  if (fmt == 'dmy') return '$dd/$mm/$y';
  // DateTime.weekday: الاثنين = 1 … الأحد = 7 ⇒ فهرس الخادم (الأحد = 0)
  if (fmt == 'words') return '${_weekdays[DateTime.utc(y, m, d).weekday % 7]} $d ${_months[m - 1]} $y';
  return '$y/$mm/$dd';
}

/// النصّ بتواريخه بالصيغة [fmt] (ymd | dmy | words) — الوقت و«صباحاً/مساءً» كما كُتبا.
String dateText(String s, Object? fmt) {
  final f = MsgFormat.normDate(fmt);
  if (f == null || s.length < 10) return s;
  return s.replaceAllMapped(_reDate, (m) {
    final y = int.parse(m[1]!);
    final mo = int.parse(m[3]!);
    final d = int.parse(m[4]!);
    if (!_validYmd(y, mo, d)) return m[0]!;
    final date = _datePart(y, mo, d, f);
    final time = m[6];
    if (time == null) return date;
    final ampm = m[8];
    final tail = ampm != null ? '$time $ampm' : time;
    if (f == 'words') return '$date، $tail';
    final sp2 = m[7];
    return '$date${m[5] ?? ''}$time${ampm != null ? '${(sp2 == null || sp2.isEmpty) ? ' ' : sp2}$ampm' : ''}';
  });
}

/// النصّ بصيغتَي الوكيل [pref] — لم يختر ⇒ كما هو حرفاً. لا يرمي.
String formatMsgText(String text, MsgFormat? pref) {
  if (text.isEmpty || pref == null) return text;
  try {
    final c = MsgFormat.normCurrency(pref.currency);
    final d = MsgFormat.normDate(pref.date);
    var s = text;
    if (c == 'dinar') {
      s = dinarText(s);
    } else if (c == 'da') {
      s = daText(s);
    }
    if (d != null) s = dateText(s, d);
    return s;
  } catch (_) {
    return text;
  }
}

/// الوصل يتبع «دينار عراقي» (المالك: الوصل «يتبع الرسالة»): «د.ع» ⇒ «دينار عراقي»؛ IQD أو لم يختر ⇒ كما هو. عملةٌ اختارها
/// «تصميم الوصل» غير «د.ع» لا تحويها النصوص أصلاً فتبقى.
String receiptCurrencyText(String s, MsgFormat? f) => f != null && f.dinar && s.contains('د.ع') ? s.replaceAll(_reDaAlone, kDinar) : s;

// «تواريخ الوصل تتبع الصيغة» (١٣ ديسمبر — المالك: «خلي تواريخ الوصل هم تتبع الصيغة»): على الوصل تاريخٌ قائمٌ بذاته وحده — وقت
// الوصل وتاريخ الانتهاء ونصٌّ كتبه المصمّم — لا جزءاً من يوزرٍ أو رمز («ali2026-01-05»، «x_2026-01-05-b»): قبله ليس حرفاً لاتينيّاً
// ولا رقماً ولا _ - @ / . : + وبعده ليس حرفاً لاتينيّاً ولا رقماً ولا _ - @ /. حرفاً كالموقع (receiptDateText في lib/msg-format.ts).
final _receiptBefore = RegExp(r'[A-Za-z0-9_\-@/.:+]');
final _receiptAfter = RegExp(r'[A-Za-z0-9_\-@/]');

// «موعد التسديد» (١٤ ديسمبر — بند 36): يومٌ مكتوبٌ قبل التاريخ مباشرةً («الخميس 2026/12/17»، وبالإنجليزيّة «Thursday …»): «بالكلمات»
// تكتب اليوم بنفسها ⇒ يُستبدل معها (لا «الخميس الخميس 17 …»)، والصيغتان الأخريان تُبقيانه كما كُتب. ذيل كلمةٍ أطول («والخميس») ليس
// يوماً. حرفاً كالموقع (receiptDateText في lib/msg-format.ts).
const _dayNames = [..._weekdays, 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
final _reDayBefore = RegExp('(^|[^\\p{L}\\p{M}])(?:${_dayNames.join('|')})[ \t ]+\$', unicode: true);

/// تواريخ نصٍّ على الوصل بصيغة رسائل الوكيل (ymd «2026/12/13 21:20» · dmy «13/12/2026 21:20» · words «الأحد 13 كانون الأول
/// 2026، 21:20») — لم يختر ⇒ كما هو حرفاً (بصمات الوصولات كما هي).
String receiptDateText(String s, MsgFormat? f) {
  final fmt = MsgFormat.normDate(f?.date);
  if (fmt == null || s.length < 10) return s;
  final out = StringBuffer();
  var last = 0;
  for (final m in _reDate.allMatches(s)) {
    final all = m[0]!;
    if (m.start > 0 && _receiptBefore.hasMatch(s[m.start - 1])) continue;
    if (m.end < s.length && _receiptAfter.hasMatch(s[m.end])) continue;
    final date = dateText(all, fmt);
    if (date == all) continue;
    var head = s.substring(last, m.start);
    // «بالكلمات» تكتب اليوم بنفسها ⇒ يومٌ مكتوبٌ قبل التاريخ مباشرةً يُستبدل معها ([_reDayBefore])
    if (fmt == 'words') head = head.replaceFirstMapped(_reDayBefore, (h) => h[1]!);
    out
      ..write(head)
      ..write(date);
    last = m.end;
  }
  if (last == 0) return s;
  out.write(s.substring(last));
  return out.toString();
}

/// نصّ الوصل بصيغتَي الوكيل: «دينار عراقي» ([receiptCurrencyText]) والتواريخ ([receiptDateText]).
String receiptFormatText(String s, MsgFormat? f) => receiptDateText(receiptCurrencyText(s, f), f);

final _reWordsDate = RegExp(
  '(?:${_weekdays.join('|')}) \\d{1,2} (?:${_months.map((m) => m.replaceAll(' ', r'\s+')).join('|')}) 20\\d{2}',
);

/// في النصّ تاريخٌ «بالكلمات» («الأحد 13 كانون الأول 2026، 21:20»، وربّما بتسميةٍ قبله «التاريخ: …») — صاغه اختيار الوكيل وحده.
bool hasWordsDate(String s) => s.length >= 15 && _reWordsDate.hasMatch(s);
