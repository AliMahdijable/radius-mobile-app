import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../core/util/phone_search.dart';
import '../models/subscriber.dart';
import 'employee_visibility.dart';
import 'merged_mode.dart';
import 'subscriber_contacts_index.dart';

/// «رقم الهاتف» في «تصفية القائمة» (١٢ ديسمبر — المالك: «فلتره معرفة اي مشترك لديه رقم وايهم ما لديه ولاتنسنى الرقم الثاني»).
///
/// - [has]: له رقمٌ يُراسَل عليه — رقمه بالشركة (الهاتف أو الموبايل) **أو** رقمه الثاني عندنا («أرقام تواصل إضافيّة»).
/// - [none]: لا هذا ولا ذاك — هؤلاء لا تصلهم رسالة.
/// - [second]: له رقمٌ ثانٍ (سواء كان له رقمٌ بالشركة أم لا).
enum PhoneFilter { has, none, second }

abstract final class PhoneFilters {
  /// أين يُعرض الفلتر: لمن يرى الهواتف، وبالقائمة الكاملة للصفحة المفتوحة وحدها — لا الحساب الكبير ([big]: صفحةٌ من الساس لا تُعدّ هنا)
  /// ولا «كل الشركات» (الأرقام الثانية لا تُجلب لغير المفتوحة). وبجدول الحاسبة ([table]) يتبع ظهور عمود «الهاتف» ([phoneColumn])
  /// لأنّ زرّه برأس ذلك العمود.
  static bool shownFor({required bool big, required bool table, required bool phoneColumn}) =>
      Sees.phones && !big && !MergedMode.active.value && (!table || phoneColumn);

  /// الأرقام الثانية للصفحة المفتوحة معروفة ⇒ العدّ والتصفية يوثق بهما. قبلها لا يُعدّ ولا يُختار خيار: من له رقمٌ ثانٍ وحده كان
  /// سيُعدّ «بلا رقم» ([SubscriberContactsIndex.known]).
  static bool get ready => SubscriberContactsIndex.known;

  /// سطر السبب حين لا تُعرف الأرقام الثانية بعد: تُجلب الآن، أو تعذّر جلبها.
  static String get waitingNote =>
      SubscriberContactsIndex.loading ? tl('جارٍ جلب الأرقام الثانية…') : tl('تعذّر جلب الأرقام الثانية — حدّث القائمة');

  /// رقمٌ حقيقيّ: سبع خاناتٍ فأكثر بعد حذف المفتاح (`00`، `964`، الصفر الأوّل) — «0» و«-» واسمٌ مكتوبٌ بخانة الهاتف ليست رقماً.
  static bool isNumber(String? raw) => raw != null && PhoneSearch.core(raw).length >= 7;

  /// رقمه بالشركة (الهاتف أو الموبايل).
  static bool hasCompany(Subscriber s) => isNumber(s.phone) || isNumber(s.mobile);

  /// رقمه الثاني عندنا — للصفحة المفتوحة ولمن يرى الهواتف ([SubscriberContactsIndex.wa2Of]).
  static bool hasSecond(Subscriber s) => isNumber(SubscriberContactsIndex.wa2Of(s));

  static bool matches(PhoneFilter f, Subscriber s) => switch (f) {
        PhoneFilter.has => hasCompany(s) || hasSecond(s),
        PhoneFilter.none => !hasCompany(s) && !hasSecond(s),
        PhoneFilter.second => hasSecond(s),
      };

  /// عدد كلّ خيارٍ بين [rows] — «لديه رقم» + «بلا رقم» = الكلّ دائماً.
  static Map<PhoneFilter, int> counts(Iterable<Subscriber> rows) {
    var has = 0, none = 0, second = 0;
    for (final s in rows) {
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
