import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../api/big_subscribers_api.dart';
import '../core/util/phone_search.dart';
import '../models/subscriber.dart';
import 'employee_visibility.dart';
import 'subscriber_contacts_index.dart';

/// «رقم الهاتف» في «تصفية القائمة» (١٢ ديسمبر — المالك: «فلتره معرفة اي مشترك لديه رقم وايهم ما لديه ولاتنسنى الرقم الثاني»).
///
/// - [has]: له رقمٌ يُراسَل عليه — رقمه بالشركة (الهاتف أو الموبايل) **أو** رقمه الثاني عندنا («أرقام تواصل إضافيّة»).
/// - [none]: لا هذا ولا ذاك — هؤلاء لا تصلهم رسالة.
/// - [second]: له رقمٌ ثانٍ (سواء كان له رقمٌ بالشركة أم لا).
enum PhoneFilter { has, none, second }

/// ما تعرضه ورقة «تصفية القائمة» ورأس عمود «الهاتف» للفلتر: الأعداد ([counts] null = لا تُعرف الآن — الخيارات باهتةٌ لا تُختار)، وهل هي
/// تقريبيّة ([approx] ⇒ «≈» قبل العدد)، وسطر الشرح أو السبب ([note]).
class PhoneFilterView {
  const PhoneFilterView({required this.counts, this.approx = false, required this.note});
  final Map<PhoneFilter, int>? counts;
  final bool approx;
  final String note;

  bool get ready => counts != null;

  /// «بلا رقم (4)» — و«≈» قبل العدد حين هو تقريبيّ؛ والاسم وحده حين لا يُعرف العدد.
  String labelOf(PhoneFilter f) =>
      counts == null ? PhoneFilters.label(f) : '${PhoneFilters.label(f)} (${approx ? '≈' : ''}${counts![f] ?? 0})';
}

abstract final class PhoneFilters {
  /// أين يُعرض الفلتر: لمن يرى الهواتف، وبالقائمة الكاملة. الحساب الكبير ([big]: صفحةٌ من الساس لا تُعدّ هنا) يُعرض له حين يعدّ له
  /// الخادم ([bigServer] — ٢٥ ديسمبر: `?phone_tab=` و`?phone=`). و«كل الشركات» (٢١ ديسمبر — المالك: «كملهن»): كلّ صفٍّ بأرقام شركته
  /// ([SubscriberContactsIndex.knownFor]). وبجدول الحاسبة ([table]) يتبع ظهور عمود «الهاتف» ([phoneColumn]) لأنّ زرّه برأس ذلك العمود.
  static bool shownFor({required bool big, required bool table, required bool phoneColumn, bool bigServer = false}) =>
      Sees.phones && (!big || bigServer) && (!table || phoneColumn);

  /// القائمة الكاملة: العدّ بين [rows] حين تُعرف الأرقام الثانية ([ready])، وإلّا السبب.
  static PhoneFilterView viewOf(Iterable<Subscriber> Function() rows) => ready
      ? PhoneFilterView(counts: counts(rows()), note: tl('رقم الشركة أو الرقم الثاني'))
      : PhoneFilterView(counts: null, note: waitingNote);

  /// الحساب الكبير (٢٥ ديسمبر — المالك: «موافق» على تعريفه): الأعداد من الخادم ([c] لتبويب الشاشة وبحثها؛ null = لم تصل بعد).
  /// «بلا رقم» هناك = حقل الهاتف فارغٌ بالشركة ولا رقم ثانٍ عندنا (القائمة الكاملة تعدّ الرقم سبع خاناتٍ فأكثر) — يُقال بالسطر، ومعه أنّ
  /// القائمة مع الفلتر مرتّبةٌ برقم الهاتف (الخادم يرتّب بما رشّح به، لا بترتيب الشاشة).
  static PhoneFilterView bigView(BigPhoneCounts? c) {
    if (c == null) return PhoneFilterView(counts: null, note: tl('جارٍ عدّ أرقام الهواتف…'));
    if (c.unsupported) {
      return PhoneFilterView(counts: null, note: tl('لا يعمل مع هذا التبويب بالقوائم الكبيرة — اختر «الكل» أو تبويب حالة'));
    }
    if (c.unavailable) return PhoneFilterView(counts: null, note: tl('تعذّر الآن عدّ أرقام الهواتف من الشركة — حدّث القائمة'));
    return PhoneFilterView(
      counts: {PhoneFilter.has: c.has, PhoneFilter.none: c.none, PhoneFilter.second: c.second},
      approx: c.approx,
      note: c.approx
          ? tl('بالقائمة الكبيرة: «بلا رقم» = حقل الهاتف فارغ بالشركة ولا رقم ثانٍ له، ومع الفلتر تُرتَّب القائمة برقم الهاتف — والأعداد تقريبيّة')
          : tl('بالقائمة الكبيرة: «بلا رقم» = حقل الهاتف فارغ بالشركة ولا رقم ثانٍ له، ومع الفلتر تُرتَّب القائمة برقم الهاتف'),
    );
  }

  /// أرقامٌ ثانية معروفة ⇒ العدّ والتصفية يوثق بهما لصفوفها. قبلها لا يُعدّ ولا يُختار خيار: من له رقمٌ ثانٍ وحده كان سيُعدّ «بلا رقم».
  /// «كل الشركات»: يكفي أن تُعرف أرقام شركةٍ — وصفّ شركةٍ لم تُعرف أرقامها خارج العدّ والتصفية ([counts]، [matches]).
  static bool get ready => SubscriberContactsIndex.anyKnown;

  /// سطر السبب حين لا تُعرف الأرقام الثانية بعد: تُجلب الآن، أو تعذّر جلبها.
  static String get waitingNote =>
      SubscriberContactsIndex.loading ? tl('جارٍ جلب الأرقام الثانية…') : tl('تعذّر جلب الأرقام الثانية — حدّث القائمة');

  /// رقمٌ حقيقيّ: سبع خاناتٍ فأكثر بعد حذف المفتاح (`00`، `964`، الصفر الأوّل) — «0» و«-» واسمٌ مكتوبٌ بخانة الهاتف ليست رقماً.
  static bool isNumber(String? raw) => raw != null && PhoneSearch.core(raw).length >= 7;

  /// رقمه بالشركة (الهاتف أو الموبايل).
  static bool hasCompany(Subscriber s) => isNumber(s.phone) || isNumber(s.mobile);

  /// رقمه الثاني عندنا — للصفحة المفتوحة ولمن يرى الهواتف ([SubscriberContactsIndex.wa2Of]).
  static bool hasSecond(Subscriber s) => isNumber(SubscriberContactsIndex.wa2Of(s));

  static bool matches(PhoneFilter f, Subscriber s) {
    // صفٌّ لم تُعرف أرقام شركته ⇒ لا يُحكم عليه (لا يُعدّ «بلا رقم» وهو قد يكون له رقمٌ ثانٍ)
    if (!SubscriberContactsIndex.knownFor(s)) return false;
    return switch (f) {
      PhoneFilter.has => hasCompany(s) || hasSecond(s),
      PhoneFilter.none => !hasCompany(s) && !hasSecond(s),
      PhoneFilter.second => hasSecond(s),
    };
  }

  /// عدد كلّ خيارٍ بين [rows] — «لديه رقم» + «بلا رقم» = الكلّ دائماً.
  static Map<PhoneFilter, int> counts(Iterable<Subscriber> rows) {
    var has = 0, none = 0, second = 0;
    for (final s in rows) {
      if (!SubscriberContactsIndex.knownFor(s)) continue;
      final two = hasSecond(s);
      if (two) second++;
      if (two || hasCompany(s)) {
        has++;
      } else {
        none++;
      }
    }
    return {PhoneFilter.has: has, PhoneFilter.none: none, PhoneFilter.second: second};
  }

  static String label(PhoneFilter f) => switch (f) {
        PhoneFilter.has => tl('لديه رقم'),
        PhoneFilter.none => tl('بلا رقم'),
        PhoneFilter.second => tl('لديه رقم ثانٍ'),
      };

  /// الاسم القصير لرأس عمود «الهاتف» بجدول الحاسبة (العمود يقول «الهاتف» فلا يُكرَّر).
  static String short(PhoneFilter f) => switch (f) {
        PhoneFilter.has => tl('لديه رقم'),
        PhoneFilter.none => tl('بلا رقم'),
        PhoneFilter.second => tl('رقم ثانٍ'),
      };
}
