/// Dashboard data shapes. Plain immutable classes — no defaults, no
/// mock constants. When real data isn't loaded yet, callers pass `null`
/// and the receiving widget renders a loading state.
library;

class DailyStats {
  const DailyStats({
    required this.activations,
    required this.debtorsCount,
    required this.debtorsTotal,
  });

  final int activations;
  final int debtorsCount;
  final int debtorsTotal;
}

class SubscribersStats {
  const SubscribersStats({
    required this.total,
    required this.active,
    required this.online,
    required this.offline,
    required this.expired,
    required this.nearExpiry,
    required this.onlineNoPlan,
    required this.disabled,
    this.neglected,
    this.debtors,
  });

  final int total;
  final int active;
  final int online;
  final int offline;
  final int expired;
  final int nearExpiry;

  /// "بدون نت" — subscribers whose session is up but plan has expired
  /// (isOnline && isExpired). Iraqi ISP colloquial: they're consuming
  /// bandwidth without a valid subscription; admin needs to either
  /// extend or disconnect them.
  final int onlineNoPlan;

  /// موقوفون بيد المدير — لا منتهون. الفرق مقصود: المنتهي يُجدَّد،
  /// والموقوف يُفعَّل.
  final int disabled;

  /// «تصميم الرئيسيّة» (١٧ ديسمبر): صفّان يختارهما الوكيل — «مهمَل» (لم يُفعَّل قطّ) و«مدينون». null = غير معروف («—» لا 0 كاذب:
  /// الحسابات الكبيرة لا تعدّ المهمَلين، والديون قد لا تُقرأ).
  final int? neglected;
  final int? debtors;
}

class WhatsAppStatus {
  const WhatsAppStatus({
    required this.connected,
    required this.phone,
    this.needsPairing = false,
    this.sendingRestricted = false,
    this.cappingWarning = false,
    this.mergedOn,
    this.mergedTotal,
    this.unknown = false,
  });

  final bool connected;
  final String phone;
  final bool needsPairing;
  final bool sendingRestricted;
  final bool cappingWarning;

  /// «كل الشركات» (٨ نوفمبر): كم صفحةً واتسابها متّصل من كم — الحبّة «واتساب N/M» بدل «متصل/منقطع». null خارج الوضع.
  final int? mergedOn;
  final int? mergedTotal;

  /// تعذّر الفحص (الشركة المختارة في «كل الشركات» لم يصل ردّها) — «تعذّر فحص واتساب» لا «منقطع» كاذبة.
  final bool unknown;
}
