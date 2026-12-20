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

/// ما يغطّيه الفحص: قائمة مسح الواجهة كما كتبها الجهاز.
String airCoverageText(String scanList) {
  final s = scanList.trim();
  if (s.isEmpty || s.toLowerCase() == 'default') return tl('يغطّي الفحص كلّ ما يسمح به الجهاز (قائمة مسحه الافتراضيّة)');
  final m = RegExp(r'^(\d{4,5})\s*-\s*(\d{4,5})$').firstMatch(s);
  return tl('يغطّي الفحص قائمة مسح الجهاز وحدها: {0}', [iso(m == null ? s : '${m.group(1)}–${m.group(2)}')]);
}

/// كم ثانيةً يترك الراديو قناته في الفحص الكامل.
int airFullSeconds(AirRadioState r) => r.monitorFor.inSeconds + MikrotikAirScan.scanFor.inSeconds;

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

/// اسم الشبكة كما يُعرض: اسمها، أو «بلا اسم» للمخفيّة.
String airSsidText(AirNetwork n) => n.ssid.trim().isEmpty ? tl('بلا اسم') : iso(n.ssid.trim());
