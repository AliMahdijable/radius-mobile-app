import '../../../api/device_changes_api.dart';
import '../../../api/link_edit_runner.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../models/link_edit.dart';
import '../../../models/radio_edit.dart';
import '../../../theme/colors.dart';
import '../radio_edit/radio_edit_text.dart';

/// نصوص «الوصلة بطرفيها» — دوالّ صِرفة تُختبر بلا شاشة.

/// عروض القناة التي تُعرض للاختيار: ما يقبله جهاز البثّ، وموضع قناة التحكّم لما هو أوسع من 20.
List<({int width, int below})> linkWidthChoices(RadioEditState ap) {
  final ros = ap.kind == RadioEditKind.routerOs;
  final band = (ap.raw['band'] ?? '').toLowerCase();
  final all = ap.widths.isEmpty ? const [5, 10, 20, 40] : ap.widths;
  return [
    for (final w in all)
      if (w < 40)
        (width: w, below: 0)
      else if (w == 40) ...[(width: 40, below: 0), (width: 40, below: 1)]
      else if (w == 80 && ros && band.contains('ac'))
        for (var i = 0; i < 4; i++) (width: 80, below: i),
  ];
}

/// سطور خطّة طرف: «التردّد: 5500 ← 5700».
List<String> linkPlanLines(RadioPlan p) => [
      for (final l in p.lines)
        tl('{0}: {1} ← {2}', [radioFieldLabel(l.what), l.from.trim().isEmpty ? '—' : iso(journalValue(l.from)), l.to.trim().isEmpty ? '—' : iso(journalValue(l.to))]),
    ];

/// نصّ التأكيد قبل التطبيق: ما يتغيّر على كلّ طرف، وبأيّ ترتيب، ومتى يعود الطرفان وحدهما.
String linkConfirmText({required String far, required String near, required RadioPlan farPlan, required RadioPlan nearPlan, required Duration farUndo}) {
  final b = StringBuffer();
  b.writeln(tl('{0} (يُغيَّر أوّلاً):', [far]));
  for (final l in linkPlanLines(farPlan)) {
    b.writeln(l);
  }
  b.writeln();
  b.writeln(tl('{0}:', [near]));
  for (final l in linkPlanLines(nearPlan)) {
    b.writeln(l);
  }
  b.writeln();
  b.writeln(tl('تنقطع الوصلة لحظاتٍ ثمّ تعود بالإعداد الجديد، فيُثبَّت الطرفان.'));
  b.write(tl('إن لم تعد خلال {0} يرجع الطرفان وحدهما لإعدادهما الحاليّ — أبقِ الشاشة مفتوحة حتى تنتهي.', [radioUndoText(farUndo)]));
  return b.toString();
}

/// خطوة التنفيذ كما تُعرض.
String linkStageText(LinkStage s, {required String far, required String near}) => switch (s) {
      LinkStage.farApply => tl('يُغيَّر {0} — وتراجعه مسلَّحٌ عليه', [far]),
      LinkStage.nearApply => tl('يُغيَّر {0}', [near]),
      LinkStage.waitLink => tl('انتظار عودة الوصلة بالإعداد الجديد'),
      LinkStage.confirmFar => tl('تثبيت {0}', [far]),
      LinkStage.confirmNear => tl('تثبيت {0}', [near]),
      LinkStage.settle => tl('التأكّد من تثبيت {0}', [far]),
      LinkStage.undo => tl('رجوع الطرفين لإعدادهما السابق'),
    };

/// المآل كما يُقال للوكيل: ماذا حدث، وما حال كلّ طرف، وما يفعله إن بقي شيء.
({String title, String detail, AppTone tone}) linkOutcomeText(LinkOutcome o, {required String far, required String near}) {
  final farLost = o.far == DeviceChangesApi.lost;
  switch (o.ending) {
    case LinkEnding.confirmed:
      return (title: tl('ثُبّت التغيير على الطرفين'), detail: tl('الوصلة قائمةٌ بالإعداد الجديد.'), tone: AppTone.success);
    case LinkEnding.nothingChanged:
      return (title: tl('لم يُغيَّر شيء'), detail: o.note.isEmpty ? tl('رفض {0} التغيير.', [far]) : o.note, tone: AppTone.warning);
    case LinkEnding.nearRefused:
      return (
        title: tl('رفض {0} التغيير', [near]),
        detail: [
          if (o.note.isNotEmpty) o.note,
          farLost ? tl('{0} كان قد تغيّر، ولم يُقرأ بعد موعد رجوعه — راجعه.', [far]) : tl('{0} عاد لإعداده السابق.', [far]),
        ].join('\n'),
        tone: farLost ? AppTone.danger : AppTone.warning,
      );
    case LinkEnding.linkNotBack:
      return (
        title: tl('لم تعد الوصلة بالإعداد الجديد — عاد الطرفان لإعدادهما السابق'),
        detail: tl('تأكّد أنّ التردّد والعرض الجديدين مقبولان على الجهازين وأنّ التردّد في قائمة مسح المحطّة.'),
        tone: AppTone.warning,
      );
    case LinkEnding.farNotConfirmed:
      return (title: tl('لم يُثبَّت {0} في مهلته — عاد الطرفان لإعدادهما السابق', [far]), detail: tl('الوصلة على إعدادها السابق.'), tone: AppTone.warning);
    case LinkEnding.mismatch:
      return (
        title: tl('{0} ثُبّت على الإعداد الجديد و{1} على إعداده السابق — الوصلة مقطوعة', [far, near]),
        detail: tl('طبّق الإعداد نفسه على {0} من «إعدادات الراديو» لتعود الوصلة.', [near]),
        tone: AppTone.danger,
      );
    case LinkEnding.unknown:
      return (
        title: tl('لم يُعرف مآل {0}', [far]),
        detail: tl('{0} على إعداده السابق. إن لم تعد الوصلة خلال دقائق فـ{1} على الإعداد الجديد — طبّقه على {0} من «إعدادات الراديو» لتعود.', [near, far]),
        tone: AppTone.danger,
      );
  }
}

/// دور الطرف: «جهاز البثّ» · «المحطّة».
String linkRoleText(bool isAp) => isAp ? tl('جهاز البثّ') : tl('المحطّة');

/// هل الهدف يغيّر شيئاً عن حال جهاز البثّ؟ (لا يُحسب «كما هو» تغييراً)
LinkTarget linkTargetFrom({required RadioEditState ap, required String freqText, required int? width, required int? below, required bool widthTouched, required String ssid}) {
  final f = freqText.trim();
  final n = int.tryParse(f);
  return LinkTarget(
    // نصٌّ ليس رقماً ⇒ قيمةٌ يرفضها المخطِّط برسالته (لا «كما هو» بصمت)
    freqMhz: f.isEmpty || n == ap.freqMhz ? null : (n ?? -1),
    widthMhz: widthTouched ? width : null,
    blocksBelow: widthTouched ? below : null,
    ssid: ssid == ap.ssid ? null : ssid,
  );
}
