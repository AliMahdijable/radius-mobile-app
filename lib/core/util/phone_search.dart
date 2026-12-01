/// البحث برقم الهاتف — رقم الشركة ورقمه الثاني (المالك ١ ديسمبر: «تطبيق الحاسبه والموبايل نريد البحث باوسطه رقم الهاتف او رقم
/// الهاتف الثاني»).
///
/// 🐛 كانت القائمة تطابق أرقام الاستعلام **حرفاً** داخل الرقم المخزَّن، والخادم يطبّع أرقام المشتركين دوليّاً (`9647…`) — فمن كتب
/// `0780…` كما يقرؤه لا يجد صاحبه، ومن كتب بأرقامٍ عربيّة (`٠٧٨٠…`) لا يجد أحداً. هنا يُقارَن «قلب» الرقم (بلا `00` ولا `964` ولا
/// الصفر الأوّل) من الطرفين، والمطابقة الحرفيّة القديمة باقيةٌ معه (ما كان يُوجد يبقى يُوجد).
///
/// بلا تعابير نمطيّة في المطابقة: تُنادى لكلّ صفٍّ (آلاف) مع كلّ ضغطة بحث.
abstract final class PhoneSearch {
  /// أقلّ ما يبدأ به البحث بالرقم — كما كانت القائمة.
  static const minDigits = 3;

  /// خانة رقمٍ لاتينيّة أو عربيّة (٠-٩) أو فارسيّة (۰-۹) ⇒ قيمتها، وإلّا -1.
  static int _digit(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x0660 && c <= 0x0669) return c - 0x0660;
    if (c >= 0x06F0 && c <= 0x06F9) return c - 0x06F0;
    return -1;
  }

  /// أرقام [s] وحدها لاتينيّةً.
  static String digits(String s) {
    final b = StringBuffer();
    for (final c in s.codeUnits) {
      final d = _digit(c);
      if (d >= 0) b.writeCharCode(0x30 + d);
    }
    return b.toString();
  }

  /// أرقام [query] اللاتينيّة إن كان يشبه رقماً (أرقامٌ لاتينيّة أو عربيّة وزينة الكتابة: `+` مسافة `-` أقواس)، وإلّا ''.
  /// استعلامٌ فيه حرف (`user2020`) ليس رقماً: كان يطابق كلّ هاتفٍ فيه 2020 (عطل ١٣ يوليو).
  static String digitsOf(String query) {
    final q = query.trim();
    if (q.isEmpty) return '';
    for (final c in q.codeUnits) {
      if (_digit(c) >= 0) continue;
      // + - ( ) ومسافاتٌ عاديّة وغير منكسرة وعلامات الاتّجاه (لصقٌ من واتساب)
      if (c == 0x2B || c == 0x2D || c == 0x28 || c == 0x29 || c == 0x20 || c == 0x09 || c == 0xA0) continue;
      if (c == 0x200E || c == 0x200F || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069)) continue;
      return '';
    }
    return digits(q);
  }

  /// قلب الرقم: أرقامه بلا `00` ثمّ بلا `964` ثمّ بلا صفرٍ أوّل — `07801234567` و`9647801234567` و`+964 780 123 4567` ⇒ `7801234567`.
  static String core(String raw) => _core(digits(raw));

  static String _core(String d) {
    var x = d;
    if (x.startsWith('00')) x = x.substring(2);
    if (x.startsWith('964')) x = x.substring(3);
    if (x.startsWith('0')) x = x.substring(1);
    return x;
  }

  /// [query] (أرقامٌ من [digitsOf]) يطابق أحد [phones]؟
  /// - حرفيّاً داخل أرقام الرقم (كما كان — ويجد آخر الرقم وإن بدأ بصفر: `0567`).
  /// - بالقلب: استعلامٌ يبدأ بمفتاحٍ (`0` أو `964` أو `00…`) يُطابق **أوّل** الرقم (`0780` ⇒ أرقام 0780 لا كلّ رقمٍ فيه 780)،
  ///   وبلا مفتاحٍ أيّ موضعٍ فيه.
  static bool matches(String query, Iterable<String?> phones) {
    if (query.length < minDigits) return false;
    final qc = _core(query);
    final anchored = query.startsWith('0') || query.startsWith('964');
    for (final p in phones) {
      if (p == null || p.isEmpty) continue;
      final pd = digits(p);
      if (pd.isEmpty) continue;
      if (pd.contains(query)) return true;
      if (qc.isEmpty) continue;
      final pc = _core(pd);
      if (anchored ? pc.startsWith(qc) : pc.contains(qc)) return true;
    }
    return false;
  }
}
