import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../models/radio_band.dart';
import 'spectrum_logic.dart';

/// نصوص «تشابك التردّدات» — دوالّ صِرفة تُختبر بلا شاشة. الأرقام اللاتينيّة معزولة الاتّجاه ([iso]).

String _n(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

/// «5810 MHz» — التردّد كما يكتبه الجهاز.
String freqText(int mhz) => iso('$mhz MHz');

/// «5800–5840».
String rangeText(RadioBand b) => iso('${_n(b.lowMhz)}–${_n(b.highMhz)}');

/// «عرض القناة 40». (لا «عرض {0}»: ذاك مفتاحٌ قائم بمعنى «اعرض» — ترجمته Show.)
String widthText(RadioBand b) => tl('عرض القناة {0}', [iso('${b.widthMhz}')]);

/// ما يشغله من الجوّ: «5800–5840»؛ ومع اتّجاه الامتداد المجهول أوسع الاحتمال بصيغته «قد يشغل 5670–5730».
String spanText(RadioBand b) => b.exact ? rangeText(b) : tl('قد يشغل {0}', [rangeText(b)]);

/// كم جهازاً في تشابكٍ يستحقّ التصرّف (على البرج نفسه أو مع مجهول الموقع).
int conflictedDevices(SpectrumReport r) => {for (final c in r.pressing) ...[c.a.id, c.b.id]}.length;

/// العنوان: النتيجة في جملة.
String spectrumHeadline(SpectrumReport r) {
  if (r.radios.isEmpty) return tl('لا تردّدات مقروءة بعد');
  final n = conflictedDevices(r);
  if (n == 0) return tl('لا تشابك بين أجهزتك المقروءة');
  if (n == 1) return tl('راديوا جهازٍ واحد على قناتين متشابكتين');
  return tl('تشابكٌ في التردّد بين {0}', [arCount(n, one: tl('جهاز'), two: tl('جهازين'), few: tl('أجهزة'), many: tl('جهازاً'))]);
}

/// السطر تحت العنوان: كم قُرئ، وما لم يُقرأ، وما هو محتمل.
String spectrumSubline(SpectrumReport r, {required int unread}) {
  final parts = <String>[
    if (r.radios.isNotEmpty)
      arCount(r.radios.length,
          one: tl('راديو واحد مقروء'), two: tl('راديوان مقروءان'), few: tl('راديوات مقروءة'), many: tl('راديو مقروءاً')),
    if (unread > 0) arCount(unread, one: tl('واحدٌ لم يُقرأ'), two: tl('اثنان لم يُقرآ'), few: tl('لم تُقرأ'), many: tl('لم يُقرأ')),
  ];
  final press = r.pressing.toList();
  if (press.isNotEmpty && press.every((c) => !c.certain)) parts.add(tl('التشابك محتمل لا مؤكَّد'));
  return parts.join(' · ');
}

/// «يتراكبان 20 MHz» · «على القناة نفسها» · «قد يتراكبان…» · «متلاصقتان بلا فاصل».
String conflictText(SpectrumConflict c) => switch (c.kind) {
      OverlapKind.same => tl('على القناة نفسها'),
      OverlapKind.adjacent => tl('متلاصقتان بلا فاصل'),
      OverlapKind.overlap => c.certain
          ? tl('يتراكبان {0}', [iso('${_n(c.mhz)} MHz')])
          : tl('قد يتراكبان حتى {0} — اتّجاه عرض القناة لم يُقرأ', [iso('${_n(c.mhz)} MHz')]),
    };

/// أين: اسم البرج، أو «الجهاز نفسه»، أو «بلا منطقة»، أو «برجان مختلفان».
String conflictSite(SpectrumConflict c, String? Function(int site) regionName) => switch (c.site) {
      SiteRelation.same => c.a.id == c.b.id ? tl('الجهاز نفسه') : (regionName(c.a.site) ?? tl('البرج نفسه')),
      SiteRelation.unknown => tl('بلا منطقة — لا يُعرف هل هما متجاوران'),
      SiteRelation.other => tl('برجان مختلفان'),
    };

String moveTitle(SpectrumMove m) => tl('انقل {0} إلى {1}', [iso(m.radio.label), freqText(m.to.controlMhz)]);

String moveDetail(SpectrumMove m) {
  // خارج الاستيفاء: مفاتيح tl داخل ‎${…}‎ لا يلتقطها مولّد جدول الترجمة
  final where = m.networkFree ? tl('فارغة من كلّ أجهزتك') : tl('فارغة على برجه — مستعملة ببرجٍ آخر');
  return '${rangeText(m.to)} · ${iso(where)}';
}

/// رقمٌ بإشارته الطباعيّة: −88 لا -88.
String signedText(int v) => v < 0 ? '−${-v}' : '$v';

String findingText(SpectrumFinding f) => switch (f.kind) {
      PollutionKind.noise => f.severe
          ? tl('ضجيج عالٍ {0}', [iso('${signedText(f.value)} dBm')])
          : tl('ضجيج مرتفع {0}', [iso('${signedText(f.value)} dBm')]),
      PollutionKind.quality =>
        tl('{0} وإشارة مشتركيه جيّدة ({1}) — تداخلٌ محتمل', [iso('CCQ ${f.value}%'), iso(signedText(f.radio.avgSignal ?? 0))]),
    };

/// «بثّ» · «محطّة» — أو null حين لم يُعرف وضعه.
String? modeText(RadioInfo r) => r.isAp == null ? null : (r.isAp! ? tl('بثّ') : tl('محطّة'));
