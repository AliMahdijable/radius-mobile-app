import 'permissions_service.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «ما يراه الموظّف» (٢٣ نوفمبر ٢٠٢٦ — المالك: «المدير يقدر يخلي الموظف ما يشوف الديون او ما يشوف اليوزرية … ضيف الهاتف …
/// عدد المشتركين»): ماذا يرى الموظّف الحاليّ. صاحب الحساب والمدير يرون كلّ شيء.
///
/// الخادم يخفي الديون والهاتف ورصيد الصفحة من ردوده (تصل null) ويرفض أقسام الديون وحدها؛ هنا تكتب الشاشات «مخفي» حيث كان الرقم
/// (لا «لا دين» كاذباً)، وتخفي اليوزر والأعداد (العمليّات والقائمة تحتاجهما فلا يخفيهما الخادم)، وأزرار الاتصال والواتساب.
abstract final class Sees {
  /// ديون المشتركين: المبالغ ومن عليه دين — ويبقى التسديد (المالك: «اي يسدّد»).
  static bool get debts => PermissionsService.sees('debts');

  /// يوزر المشترك — الاسم العربيّ بداله، والبحث باليوزر يبقى يشتغل.
  static bool get usernames => PermissionsService.sees('usernames');

  /// هاتف المشترك وأرقام تواصله وأزرار الاتصال والواتساب.
  static bool get phones => PermissionsService.sees('phones');

  /// أعداد المشتركين: كارت المشتركين بالرئيسيّة وأعداد التبويبات.
  static bool get counts => PermissionsService.sees('counts');

  /// رصيد الصفحة ونقاطها.
  static bool get balance => PermissionsService.sees('balance');

  /// «يرى سعر الباقة وكلفتها» (٣٠ نوفمبر — المالك: «كلفة الباقة والسعر المطلوب تكون من صلاحيه المدير اخفاءاها ع الموظف»):
  /// المبلغ المطلوب وسعر الباقة وسعر البيع والخصومات والسعر الثابت، وكلفة الباقة على الوكيل (سعر الشراء) والأرباح.
  /// للشاشات وحدها كاليوزر: نافذة التفعيل في كلّ الشركات تُرجع سعرها مع الطلب أساساً للحساب، فالأرقام تبقى بالطلب ولا تُعرض.
  /// يبقى: يفعّل نقديّاً وآجلاً وجزئيّاً، والوصل المطبوع ورسالة المشترك بسعرهما (للمشترك)، والمبالغ المستلَمة فعلاً.
  static bool get prices => PermissionsService.sees('prices');

  /// مبلغٌ هو سعرٌ أو كلفة: «مخفي» حين أخفاه المدير، وإلّا [shown].
  static String price(String shown) => prices ? shown : kHiddenWord;

  /// اسم المشترك للعرض: الاسم، وإلّا اليوزر حين يُرى، وإلّا «بلا اسم».
  /// اليوزر مخفيّ ⇒ اسمٌ هو اليوزر نفسه «بلا اسم» أيضاً: `Subscriber.fullName` يرجع اليوزر لمن لا اسم له، وبعض
  /// الوكلاء يكتبون اليوزر بحقل الاسم.
  static String nameOf(String? name, String username) {
    final n = (name ?? '').trim();
    if (usernames) return n.isNotEmpty ? n : username;
    if (n.isEmpty || n.toLowerCase() == username.trim().toLowerCase()) return kNoNameWord;
    return n;
  }
}

/// ما يُكتب بمكان صنفٍ أخفاه المدير.
String get kHiddenWord => tl('مخفي');

/// مشتركٌ بلا اسمٍ واليوزر مخفيّ.
String get kNoNameWord => tl('بلا اسم');
