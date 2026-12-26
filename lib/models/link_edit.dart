import 'package:flutter/foundation.dart';

import 'radio_edit.dart';

/// «الوصلة بطرفيها» (٢٦ ديسمبر — من خطّة المرحلة الثالثة: «اللنك بطرفيه، البعيد أوّلاً»؛ المالك: «لا كلها ب ٢٢٢»).
///
/// تغييرٌ يلزمه الطرفان معاً (اسم الشبكة، عرض القناة، تردّدٌ خارج قائمة مسح المحطّة): لو غُيّر طرفٌ وحده انقطعت الوصلة، والطرف
/// الذي نصله **عبرها** لا يعود يُوصَل ليُلحَق بصاحبه. فيُغيَّر البعيد أوّلاً (نفقده لحظتها — وتراجعه مسلَّحٌ عليه)، ثمّ القريب،
/// فتعود الوصلة بالإعداد الجديد ويُثبَّت الطرفان؛ وكلّ ما سوى ذلك ⇒ يرجع الطرفان وحدهما لما كانا عليه.
///
/// هذا الملفّ حسابٌ صِرف: هل الحالان طرفا وصلةٍ واحدة؟ وما خطّة كلّ طرف؟ ([RadioEditPlanner] يحكم كلّ طرفٍ بقواعده).

/// ما يطلبه الوكيل للوصلة كلّها. null = «كما هو».
@immutable
class LinkTarget {
  const LinkTarget({this.freqMhz, this.widthMhz, this.blocksBelow, this.ssid});
  final int? freqMhz;
  final int? widthMhz;

  /// موضع قناة التحكّم داخل العرض (لعرض ≥ 40).
  final int? blocksBelow;
  final String? ssid;

  bool get isEmpty => freqMhz == null && widthMhz == null && ssid == null;
}

/// خطّة الوصلة: لكلّ طرفٍ خطّته (ما يُكتب وبمَ يُستعاد).
@immutable
class LinkPlan {
  const LinkPlan({required this.ap, required this.sta});

  /// جهاز البثّ (نقطة الوصول).
  final RadioPlan ap;

  /// المحطّة.
  final RadioPlan sta;
}

class LinkEditPlanner {
  LinkEditPlanner._();

  /// هل تغطّي قائمة مسح المحطّة تردّداً؟ true/false، أو null لقائمةٍ بصيغةٍ لا تُقرأ هنا.
  /// ميكروتك: «default» أو فارغ = نطاق الجهاز كلّه · «5180-5825» · «5200,5300-5400». يوبيكويتي: فارغ = كلّ التردّدات · «5180,5200».
  @visibleForTesting
  static bool? scanCovers(String scanList, int freq) {
    final v = scanList.trim().toLowerCase();
    if (v.isEmpty || v == 'default') return true;
    for (final tok in v.split(',')) {
      final m = RegExp(r'^\s*(\d{4})(?:\s*-\s*(\d{4}))?\s*$').firstMatch(tok);
      if (m == null) return null;
      final a = int.parse(m.group(1)!), b = m.group(2) == null ? a : int.parse(m.group(2)!);
      if (freq >= a && freq <= b) return true;
    }
    return false;
  }

  /// هل [ap] و[sta] طرفا وصلةٍ واحدةٍ قائمة؟ يرمي [RadioEditException] بسببٍ يُعرض حين لا.
  static void check(RadioEditState ap, RadioEditState sta) {
    if (!ap.isAp || sta.isAp) {
      throw RadioEditException('الوصلة طرفان: جهاز بثٍّ ومحطّته — اختر الطرف الآخر الصحيح', code: 'refused');
    }
    if (ap.pending != null || sta.pending != null) {
      throw RadioEditException('على أحد الطرفين تغييرٌ لم يُثبَّت — احسمه من «إعدادات الراديو» أوّلاً', code: 'refused');
    }
    if (ap.ssid.isEmpty || ap.ssid != sta.ssid) {
      throw RadioEditException('اسم الشبكة على الطرفين مختلف — ليسا طرفَي وصلةٍ واحدة', code: 'refused');
    }
    // بلا محطّةٍ متّصلة الآن لا يُعرف بعد التغيير هل «عادت» الوصلة — وهو ما يُحكم به على التثبيت
    if ((ap.clients ?? 0) < 1) {
      throw RadioEditException('جهاز البثّ لا يرى محطّةً متّصلة الآن — الوصلة ليست قائمة، فلا يُعرف بعد التغيير هل عادت', code: 'refused');
    }
  }

  /// يتحقّق أنّ [ap] و[sta] طرفا وصلةٍ قائمة ([check]) ثمّ يبني خطّة كلّ طرف. يرمي [RadioEditException] بسببٍ يُعرض.
  static LinkPlan plan(RadioEditState ap, RadioEditState sta, LinkTarget t) {
    check(ap, sta);
    if (t.isEmpty) throw RadioEditException('لا تغيير يُطبَّق', code: 'refused');

    // المحطّة تتبع تردّد نقطة وصولها ما دام في قائمة مسحها — فإن لم يكن وُسّعت القائمة به
    String? scan;
    final f = t.freqMhz;
    if (f != null && f != ap.freqMhz) {
      final covers = scanCovers(sta.scanList, f);
      if (covers == null) {
        throw RadioEditException('قائمة مسح المحطّة بصيغةٍ لا تُقرأ هنا — وسّعها من صفحة الجهاز لتشمل التردّد $f ثمّ أعد', code: 'unsupported');
      }
      if (!covers) scan = '${sta.scanList.trim()},$f';
    }

    final apPlan = RadioEditPlanner.plan(ap, RadioTarget(freqMhz: t.freqMhz, widthMhz: t.widthMhz, blocksBelow: t.blocksBelow, ssid: t.ssid));
    final staPlan = RadioEditPlanner.plan(sta, RadioTarget(widthMhz: t.widthMhz, blocksBelow: t.blocksBelow, ssid: t.ssid, scanList: scan));
    if (apPlan.isEmpty && staPlan.isEmpty) throw RadioEditException('الطرفان على هذا الإعداد أصلاً — لا تغيير', code: 'refused');
    if (staPlan.isEmpty) {
      throw RadioEditException('لا شيء يلزم تغييره على المحطّة (تتبع جهاز البثّ وحدها) — غيّر جهاز البثّ من «إعدادات الراديو»', code: 'refused');
    }
    if (apPlan.isEmpty) {
      throw RadioEditException('جهاز البثّ على هذا الإعداد أصلاً — عدّل المحطّة وحدها من «إعدادات الراديو»', code: 'refused');
    }
    return LinkPlan(ap: apPlan, sta: staPlan);
  }
}
