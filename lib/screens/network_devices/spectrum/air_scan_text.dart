import '../../../api/mikrotik_air_scan.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../models/air_scan.dart';
import '../../../theme/colors.dart';
import 'spectrum_text.dart';

/// نصوص «فحص الجوّ» — دوالّ صِرفة تُختبر بلا شاشة.

/// «6%» · «أقلّ من 1%» — نسبة انشغالٍ مقرَّبة.
String airPct(double v) => v < 1 ? '<1%' : '${v.round()}%';

/// هادئ (دون 10٪) · متوسّط (دون 30٪) · مزدحم.
AppTone airTone(double usePct) => usePct < 10 ? AppTone.success : (usePct < 30 ? AppTone.warning : AppTone.danger);

/// «5385 / 20» — قناة الراديو وعرضها، أو «قناته لم تُقرأ».
String airBandText(AirRadioState r) => r.band == null ? tl('قناته لم تُقرأ') : iso('${r.band!.controlMhz} / ${r.band!.widthMhz}');

/// «7 متّصلين الآن» · «بلا متّصلين الآن» · «عدد المتّصلين لم يُقرأ».
String airClientsText(AirRadioState r) {
  final n = r.clients;
  if (n == null) return tl('عدد المتّصلين لم يُقرأ');
  if (n == 0) return tl('بلا متّصلين الآن');
  return tl('{0} الآن', [arCount(n, one: tl('متّصل واحد'), two: tl('متّصلان'), few: tl('متّصلين'), many: tl('متّصلاً'))]);
}

/// «5200–5400» مدىً لا ينكسر وسط السطر: الشرطة تلتصق بما بعدها (U+2060) — على الشاشة الضيّقة ينزل المدى كاملاً لسطرٍ
/// تالٍ، لا «5200–» في سطر و«5400» في آخر.
String airRangeText(Object low, Object high) => iso('$low–\u2060$high');

/// ما يغطّيه الفحص: قائمة مسح الواجهة كما كتبها الجهاز.
String airCoverageText(String scanList) {
  final s = scanList.trim();
  if (s.isEmpty || s.toLowerCase() == 'default') return tl('يغطّي الفحص كلّ ما يسمح به الجهاز (قائمة مسحه الافتراضيّة)');
  final m = RegExp(r'^(\d{4,5})\s*-\s*(\d{4,5})$').firstMatch(s);
  return tl('يغطّي الفحص قائمة مسح الجهاز وحدها: {0}', [m == null ? iso(s) : airRangeText(m.group(1)!, m.group(2)!)]);
}

/// ما يغطّيه فحص هذا الراديو: قائمة مسحه (RouterOS)، أو تردّدات الجهاز كلّها (airOS) — وما لم يُقرأ يُقال.
String airRadioCoverageText(AirRadioState r) {
  if (r.kind != AirRadioKind.airOs) return airCoverageText(r.scanList);
  if (r.freqs.isEmpty) return tl('قائمة تردّدات الجهاز لم تُقرأ — تُعرض الشبكات بلا اقتراح قناة');
  return tl('يمرّ الفحص على تردّدات الجهاز كلّها: {0}', [airRangeText(r.freqs.first, r.freqs.last)]);
}

/// كم ثانيةً يترك الراديو قناته في الفحص الكامل: مدّة فحص الشبكات المقدَّرة (airOS)، أو القياس ثمّ الشبكات (RouterOS).
int airFullSeconds(AirRadioState r) => r.surveyFor?.inSeconds ?? (r.monitorFor.inSeconds + MikrotikAirScan.scanFor.inSeconds);

/// ما يفعله الفحص الكامل لهذا الراديو — سطرٌ تحت زرّه.
String airFullHintText(AirRadioState r) => r.measuresUse
    ? tl('يقيس انشغال التردّدات ويرى الشبكات حوله — الراديو يترك قناته نحو {0} ثانية.', [airFullSeconds(r)])
    : tl('يرى الشبكات حوله على تردّدات الجهاز كلّها — الراديو يترك قناته نحو {0} ثانية. يوبيكويتي لا يقيس نسبة الانشغال.',
        [airFullSeconds(r)]);

/// نصّ التأكيد قبل الفحص الكامل — بأرقام الراديو الآن. [link]: الجهاز مسجَّل لنكاً (ما خلفه ينقطع معه).
String airConfirmText(AirRadioState r, {bool link = false}) {
  final secs = airFullSeconds(r);
  final n = r.clients;
  final String who;
  if (n == null) {
    who = tl('عدد المتّصلين عليه لم يُقرأ — من كان عليه ينقطع نحو {0} ثانية ثمّ يعود وحده.', [secs]);
  } else if (n == 0) {
    who = tl('لا متّصلين عليه الآن. الراديو يترك قناته نحو {0} ثانية ليقيس الجوّ ثمّ يعود.', [secs]);
  } else {
    who = tl('عليه {0} الآن: ينقطعون نحو {1} ثانية أثناء الفحص ثمّ يعودون وحدهم — الأفضل خارج وقت الذروة.',
        [arCount(n, one: tl('متّصل واحد'), two: tl('متّصلان'), few: tl('متّصلين'), many: tl('متّصلاً')), secs]);
  }
  final behind = link || n == 1 ? tl(' وإن كان راديو وصلةٍ بين برجين فكلّ ما خلفها ينقطع المدّة نفسها.') : '';
  return '$who$behind';
}

/// «يقيس انشغال التردّدات… 3 من 8 ث».
String airStepText(AirScanStep step, int done, int total) => switch (step) {
      AirScanStep.usage => tl('يقيس انشغال التردّدات… {0} من {1} ث', [done, total]),
      AirScanStep.networks => tl('يبحث عن الشبكات حوله… {0} من {1} ث', [done, total]),
      AirScanStep.verify => tl('يتأكّد أنّ الراديو عاد لقناته…'),
    };

/// «فحص كامل · قبل 3 د» — نوع الفحص وعمره.
String airWhenText(AirScan s, DateTime now) {
  final mins = now.difference(s.at).inMinutes;
  final kind = s.background ? tl('فحص خفيف') : tl('فحص كامل');
  // خارج الاستيفاء: مفاتيح tl داخل ‎${…}‎ لا يلتقطها مولّد جدول الترجمة
  final when = mins < 1 ? tl('الآن') : humanMinutesAgo(mins);
  return '$kind · $when';
}

/// «انشغال 6% · ذروة 12%».
String airUseText(double use, double peak) => tl('انشغال {0} · ذروة {1}', [iso(airPct(use)), iso(airPct(peak))]);

/// «شبكة واحدة عليها» · «شبكتان عليها» · «3 شبكات عليها» · «12 شبكةً عليها» — جملةٌ كاملة لكلّ صيغة عدد (لا «شبكة» وحدها:
/// مفتاحها قائمٌ بمعنى المفرد، والجدول لا يفرّق بالتنوين).
String _netsOn(int n) {
  if (n == 1) return tl('شبكة واحدة عليها');
  if (n == 2) return tl('شبكتان عليها');
  final r = n % 100;
  return r >= 3 && r <= 10 ? tl('{0} شبكات عليها', [n]) : tl('{0} شبكةً عليها', [n]);
}

/// «لا شبكة مرئيّة عليها» · «3 شبكات عليها، أقواها −78».
String airNeighborsText(int n, int? strongest) {
  if (n == 0) return tl('لا شبكة مرئيّة عليها');
  return strongest == null ? _netsOn(n) : tl('{0}، أقواها {1}', [_netsOn(n), iso(signedText(strongest))]);
}

/// لون حال قناةٍ بالشبكات المرئيّة عليها: خالية أخضر · قويّة (من −65) أحمر · من −75 كهرمانيّ · أضعف محايد.
AppTone airNetTone(int n, int? strongest) {
  if (n == 0) return AppTone.success;
  if (strongest == null) return AppTone.warning;
  return strongest >= -65 ? AppTone.danger : (strongest >= AirScan.strongDbm ? AppTone.warning : AppTone.neutral);
}

/// «نافذة خالية 5840–5895» — المدى الذي تقع فيه القناة المقترحة بلا شبكةٍ مرئيّة.
String airWindowText(({double low, double high}) w) => tl('نافذة خالية {0}', [airRangeText(w.low.round(), w.high.round())]);

/// هل المقترحة أهدأ من قناته بالشبكات المرئيّة؟ خاليةٌ وقناته عليها شبكات ⇒ نعم؛ قناته خالية ⇒ لا؛ وإلّا أضعف شبكاتٍ ⇒ نعم.
/// null حين لا إشارة تُقارَن.
bool? airBetterByNetworks(AirPick p, int ownCount, int? ownStrongest) {
  if (p.neighbors == 0) return ownCount > 0;
  if (ownCount == 0) return false;
  if (p.strongest == null || ownStrongest == null) return null;
  return p.strongest! < ownStrongest;
}

/// اسم الشبكة كما يُعرض: اسمها، أو «بلا اسم» للمخفيّة.
String airSsidText(AirNetwork n) => n.ssid.trim().isEmpty ? tl('بلا اسم') : iso(n.ssid.trim());
