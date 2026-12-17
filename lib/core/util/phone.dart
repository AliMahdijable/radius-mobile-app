/// الرقم المحلّي للاتصال والنسخ.
///
/// 🐛 طلب المستخدم ٢٠٢٦-١٠-٠٥ (`docs/subscriber-phone-call-prompt.md`):
/// «هذا الزرّ مفروض يتفعّل الاتصال كما معروف بالعراق: يتّصل بس بدون
/// مفتاح الدولة. والنسخ واللصق هم كذلك».
///
/// الخادم يُطبّع أرقام المشتركين إلى الصيغة الدوليّة (`07x` ← `9647x`)،
/// فما يصل التطبيق `9647XXXXXXXXX` غالباً. وهي صيغةٌ صحيحةٌ للواتساب
/// ومربكةٌ للاتصال والنسخ: المشغّل يريد `07827381676` كما يكتبه ويقرؤه.
///
/// ⚠️ **لا تُستعمل مع الواتساب.** `wa.me` يشترط مفتاح الدولة، فتحويله
/// محلّيّاً يفتح محادثةً لرقمٍ آخر أو لا يفتح شيئاً.
library;

/// يُحوّل [raw] إلى الصيغة المحلّيّة، أو يُعيده كما وصل إن لم يُفهَم.
///
/// [countryCode] معامل لا ثابت: المنصّة قد تخدم دولاً أخرى، والرقم
/// لا يُكتب مكرّراً في كلّ موضع استعمال.
///
/// | المدخل | المخرج |
/// |---|---|
/// | `9647827381676` | `07827381676` |
/// | `+964 782 738 1676` | `07827381676` |
/// | `009647827381676` | `07827381676` |
/// | `07827381676` | كما هو |
/// | `7827381676` | `07827381676` |
/// | `447911123456` | **كما وصل** |
///
/// ⚠️ **ما لا يُفهَم يُعاد كما وصل، ولا تُخترَع له صيغة.** رقمٌ أجنبيٌّ
/// حُوِّل بالقوّة يصير رقماً آخر — وطالبُ الدعم يتّصل بغريب.
String localPhone(String raw, {String countryCode = '964'}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;

  // الخانات وحدها: المسافات والشرطات والأقواس و`+` زينةُ عرضٍ لا هويّة.
  var d = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.isEmpty) return trimmed;

  // بادئة الخروج الدوليّة قبل مفتاح الدولة، لا بعده.
  if (d.startsWith('00$countryCode')) {
    d = d.substring(2);
  }
  if (d.startsWith(countryCode)) {
    final rest = d.substring(countryCode.length);
    // ⚠️ الاشتراط على الباقي لا على البادئة وحدها: رقمٌ أجنبيٌّ قد
    // يبدأ صدفةً بالمفتاح نفسه، وقصُّه منه يُنتج رقماً لا وجود له.
    if (rest.length >= 9 && rest.length <= 10) {
      return rest.startsWith('0') ? rest : '0$rest';
    }
    return trimmed;
  }

  if (d.startsWith('0')) return d;

  // عشر خاناتٍ بلا صفرٍ ولا مفتاح — صيغةٌ شائعةٌ في الإدخال اليدويّ.
  if (d.length == 10) return '0$d';

  return trimmed;
}

/// أرقامٌ عربيّة (٠-٩) وفارسيّة (۰-۹) ⇒ لاتينيّة؛ والباقي كما هو.
String latinDigits(String s) => s
    .replaceAllMapped(RegExp('[\u0660-\u0669]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}')
    .replaceAllMapped(RegExp('[\u06f0-\u06f9]'), (m) => '${m[0]!.codeUnitAt(0) - 0x06f0}');

/// رقم الهاتف ⇒ أرقام الواتساب الدوليّة — **لكلّ رابط واتساب** (`whatsapp://send` و`wa.me`).
///
/// 🐛 المالك ٢١ نوفمبر (بصورة وكيل: «Couldn't look up phone number 07812180744 … missing a country code»): «٠٧x / 0096 …
/// الدالة العدنا تسوي هيج نوع تصحيح، تأكّد من تعميمها بالعمليات اليدوي والجداول والتلقائي». وكلاءٌ كثيرون يكتبون أرقام
/// مشتركيهم بلا مفتاح الدولة، والقائمة لا تصل دائماً مطبَّعةً من الخادم (الحساب الكبير، ايرث لنك، الشركات المُضافة…)،
/// وواتساب لا يفتح محادثةً لرقمٍ بلا مفتاح.
///
/// | المدخل | المخرج |
/// |---|---|
/// | `07812180744` · `٠٧٨١٢١٨٠٧٤٤` · `7812180744` | `9647812180744` |
/// | `009647812180744` · `+964 781 218 0744` · `964 0781 218 0744` | `9647812180744` |
/// | `+44 7911 123456` · `00447911123456` | `447911123456` (أجنبيّ: كما هو بلا + ولا 00) |
/// | `0781218074` (ناقص) | كما هو أرقاماً — لا يُخترع له رقم |
///
/// القواعد نفسها في الخادم (`whatsapp/phoneNorm.js` waDigits) والموقع (`lib/wa-phone.ts` waPhone).
///
/// «رقمان بحقلٍ واحد» (١٧ ديسمبر — المالك: «عندك جدولات وتذكير الديون مادز للشخص اذا عده رقمين البقية هم تاكد منهم»): وكلاءٌ
/// يكتبون رقمَي المشترك بحقل الهاتف نفسه («0780… 0770…»، «…/…»، أو ملصوقين) فكانا يُلصقان رقماً من ٢٢–٢٤ خانة لا يفتح محادثة
/// ⇒ ما لم يكن الحقل رقماً واحداً صالحاً: أوّل رقمٍ عراقيٍّ تامٍّ فيه ([waPhones]). لا يُخترع رقم.
String waPhone(String raw) {
  final d = _waPhoneOne(raw);
  if (d.isEmpty || _iraqMobile.hasMatch(d)) return d;
  final many = waPhones(raw);
  return many.isNotEmpty ? many.first : d;
}

/// القاعدة كما كانت حرفاً (حتى ١٧ ديسمبر).
String _waPhoneOne(String raw) {
  var d = latinDigits(raw).replaceAll(RegExp(r'[^0-9]'), '');
  if (d.isEmpty) return '';
  if (d.startsWith('00')) d = d.substring(2);
  if (RegExp(r'^96407\d{9}$').hasMatch(d)) d = '964${d.substring(4)}';
  if (RegExp(r'^07\d{9}$').hasMatch(d)) return '964${d.substring(1)}';
  if (RegExp(r'^7\d{9}$').hasMatch(d)) return '964$d';
  return d;
}

final RegExp _iraqMobile = RegExp(r'^9647\d{9}$');

/// أرقامٌ لاتينيّة متّصلة ⇒ 9647XXXXXXXXX إن كانت رقماً عراقيّاً تامّاً بأيّ صيغة، وإلّا ''.
String _iraqOf(String digits) {
  var d = digits;
  if (d.startsWith('00')) d = d.substring(2);
  if (RegExp(r'^96407\d{9}$').hasMatch(d)) d = '964${d.substring(4)}';
  if (_iraqMobile.hasMatch(d)) return d;
  if (RegExp(r'^07\d{9}$').hasMatch(d)) return '964${d.substring(1)}';
  if (RegExp(r'^7\d{9}$').hasMatch(d)) return '964$d';
  return '';
}

/// أرقامٌ ملصوقة بلا فاصل ⇒ أرقامها إن انقسمت كلّها أرقاماً عراقيّة تامّة، وإلّا null.
List<String>? _gluedOf(String g, int depth) {
  if (g.isEmpty) return const <String>[];
  if (depth > 3) return null;
  for (final len in const [15, 14, 13, 11, 10]) {
    if (g.length < len) continue;
    final n = _iraqOf(g.substring(0, len));
    if (n.isEmpty) continue;
    final rest = _gluedOf(g.substring(len), depth + 1);
    if (rest != null) return [n, ...rest];
  }
  return null;
}

/// مجموعات أرقامٍ متتالية ⇒ تقسيمها كلّها أرقاماً عراقيّة تامّة (المتجاورة تكوّن رقماً واحداً: «0780 123 4567»)، أو null.
List<String>? _partition(List<String> groups) {
  final n = groups.length;
  if (n == 0 || n > 40) return null;
  final memo = <int, List<String>?>{};
  List<String>? go(int i) {
    if (i == n) return const <String>[];
    if (memo.containsKey(i)) return memo[i];
    List<String>? out;
    var acc = '';
    for (var j = i; j < n; j++) {
      acc += groups[j];
      if (j > i && acc.length > 15) break;
      final num = _iraqOf(acc);
      if (num.isNotEmpty) {
        final rest = go(j + 1);
        if (rest != null) {
          out = [num, ...rest];
          break;
        }
      } else if (j == i && acc.length >= 20) {
        final glued = _gluedOf(acc, 0);
        if (glued != null && glued.length >= 2) {
          final rest = go(j + 1);
          if (rest != null) {
            out = [...glued, ...rest];
            break;
          }
        }
      }
      if (acc.length > 15) break;
    }
    memo[i] = out;
    return out;
  }

  return go(0);
}

// داخل الرقم الواحد: مسافات و- و. و() و+ وعلامات الاتّجاه والمسافة الثابتة. ما سواها (/ \ , ، ; | حروفٌ مثل «و») يفصل رقماً عن رقم.
final RegExp _strongSep = RegExp('[^0-9\\s+\\-.()\u00a0\u200e\u200f\u202a-\u202e\u2066-\u2069]+');

/// كلّ الأرقام العراقيّة التامّة في الحقل بالترتيب وبلا تكرار: «0780… 0770…» ⇒ [9647…, 9647…]. مقطعٌ (بين فواصل قويّة) لا
/// ينقسم كلّه أرقاماً تامّة يُترك — لا يُخترع رقم. الأجنبيّ ليس هنا (يبقى لـ[waPhone] كما هو). (= الخادم phoneNorm.phonesIn)
List<String> waPhones(String raw) {
  final out = <String>[];
  final s = latinDigits(raw);
  if (!RegExp(r'[0-9]').hasMatch(s)) return out;
  for (final chunk in s.split(_strongSep)) {
    final groups = RegExp(r'[0-9]+').allMatches(chunk).map((m) => m[0]!).toList();
    if (groups.isEmpty) continue;
    final nums = _partition(groups);
    if (nums == null) continue;
    for (final x in nums) {
      if (!out.contains(x)) out.add(x);
    }
  }
  return out;
}
