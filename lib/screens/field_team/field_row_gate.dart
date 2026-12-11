import '../../api/field_team_api.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// حال «الصيانة والمبيعات» لصفّ مشترك (١١ ديسمبر — «كل الشركات»، المالك: «مثلا إرسال تكت للصيانة… ما يحتاج يتنقل ويفتح شركة
/// منفردة»):
///   • صفٌّ بلا مفتاح شركة (الوضع العاديّ، وصفّ المفتوحة من إشعارٍ أو تذكرة) ⇒ ملخّص الجلسة المفتوحة ([FieldTeamState.gate]) كما
///     كان حرفاً، ولا قفل.
///   • صفّ شركةٍ بمفتاحها ⇒ ملخّص **شركته** بطلبها الموجَّه ([FieldTeamCompanies]): الفريق فريق صفحته والمهمّة عنده. ما لم يُقرأ
///     بعد لا يُعرض ([visible] false)، والكتابة مقفلةٌ بسببها حين لا يقبلها الخادم موجَّهةً لهذه الشركة الآن ([routedOff])، أو
///     حين يكون الموظّف على صفحةٍ ليست صفحته الحاليّة ([MergedMode.writeLockFor]).
class FieldRowGate {
  const FieldRowGate({
    required this.visible,
    required this.canManage,
    required this.canReopen,
    this.routedOff = false,
    this.employeeLock,
  });

  /// القسم مفعّلٌ لصفحة هذا الصفّ (وإلّا لا يظهر شيء).
  final bool visible;

  /// يديره هذا المستخدم فيها (المدير، أو موظّفٌ بصلاحيّة «الصيانة والمبيعات») — وإلّا مقفلٌ بمكانه.
  final bool canManage;

  /// إعادة الفتح والاستئناف وتغيير المُسندة والإلغاء.
  final bool canReopen;

  /// الخادم لا يقبل كتابة القسم الموجَّهة لهذه الشركة الآن (مفتاحه field_routed) — تُنفَّذ من صفحتها وحدها.
  final bool routedOff;

  /// «كل الصفحات» للموظّف: الكتابة على صفحةٍ ليست صفحته الحاليّة مقفلةٌ بهذا السبب.
  final String? employeeLock;

  /// سبب قفل إجراءات المهمّة (إسناد · ملاحظة · إلغاء · إعادة فتح) من هنا — null: مفتوحة.
  String? get blocked => routedOff ? openCompanyOnlyText() : employeeLock;

  /// سبب قفل «أرسل للصيانة» من هنا — null: مفتوح.
  String? get sendBlocked => routedOff ? tl('افتح الشركة وحدها لإرسال مشتركها للصيانة') : employeeLock;

  /// يرسل للصيانة من هذا الصفّ.
  bool get canSend => visible && canManage && blocked == null;

  static String openCompanyOnlyText() => mergedWord(
        tl('إجراءات صيانة هذه الشركة من صفحتها الآن — افتح الشركة وحدها'),
        tl('إجراءات صيانة هذه الصفحة منها الآن — انتقل إليها من «صفحاتي»'),
      );

  /// بيانات الدخول للفنّي (يوزر المشترك وكلمة مروره) لا تُرسل ولا تُسحب من «كل الشركات».
  static String credentialsOpenOnlyText() => mergedWord(
        tl('بيانات الدخول للفنّي تُرسل من صفحة الشركة — افتح الشركة وحدها'),
        tl('بيانات الدخول للفنّي تُرسل من الصفحة نفسها — انتقل إليها من «صفحاتي»'),
      );

  static FieldRowGate of(String? companyKey) {
    if (companyKey == null) {
      final g = FieldTeamState.gate.value;
      return FieldRowGate(visible: g?.available ?? false, canManage: g?.canManage ?? false, canReopen: g?.canReopen ?? true);
    }
    final s = FieldTeamCompanies.peek(companyKey);
    if (s == null) return const FieldRowGate(visible: false, canManage: false, canReopen: false);
    final open = s.routedWrites == true;
    return FieldRowGate(
      visible: s.available,
      canManage: s.canManage,
      canReopen: s.canReopen,
      routedOff: !open,
      employeeLock: open ? MergedMode.writeLockFor(companyKey) : null,
    );
  }
}
