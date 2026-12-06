/// «تغيير الباقة» للمشروع الوطنيّ من «تعديل» (٦ ديسمبر — قرار المالك «٢»، الخادم 294d6ff2 `server/watani/wataniPlanSchedule.js`).
///
/// البوّابة لا تعدّل بيانات المشترك من هنا (قدرة `subscribers.edit` false)، فـ«تعديل» الوطنيّ = تغيير الباقة وحدها:
///   • «حالاً» — عبر «تفعيل» بالباقة المختارة (يبدأ الجديد الآن لشهرٍ كامل ويضيع الباقي بلا استرداد؛ والدفع كأيّ تفعيل).
///   • «عند الانتهاء» — جدولةٌ عند البوّابة، لا يُخصم شيءٌ الآن، والبيع/الدين والكلفة يوم تبدأ (خلف مفتاح `watani_plansched`).
///
/// الخادم يرسل الحال في `GET /api/v2/subscribers/:idx/profile-change` ⇒ `paid_change`، والمعاينة في
/// `GET …/plan-schedule?profile_id=`، والجدولة `POST …/plan-schedule`، والإلغاء `POST …/cancel-profile-change`.
library;

num? _num(Object? v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v.replaceAll(',', '').trim());
  return null;
}

int? _int(Object? v) {
  return _num(v)?.round();
}

String _str(Object? v) {
  final s = v?.toString().trim() ?? '';
  return s.toLowerCase() == 'null' ? '' : s;
}

bool? _flag(Object? v) {
  if (v is bool) return v;
  if (v == 1 || v == '1' || v == 'true') return true;
  if (v == 0 || v == '0' || v == 'false') return false;
  return null;
}

/// نوع الدفع يوم يبدأ التغيير — كتسميات التفعيل عند الخادم.
enum NationalPayType {
  debt('non-cash'),
  cash('cash'),
  partial('partial-cash');

  const NationalPayType(this.wire);
  final String wire;

  static NationalPayType? fromWire(Object? v) {
    final s = _str(v);
    for (final t in values) {
      if (t.wire == s) return t;
    }
    return null;
  }
}

/// تغييرٌ مجدول ينتظر عند البوّابة.
class NationalPendingPlan {
  const NationalPendingPlan({
    required this.profileName,
    required this.startsAt,
    this.profileId,
    this.ours = false,
    this.payType,
    this.price,
    this.unconfirmed = false,
  });

  final int? profileId;
  final String profileName;

  /// موعد البدء كما قاله الخادم («2026-12-20 10:00») — قد يكون فارغاً.
  final String startsAt;

  /// جُدول من عندنا (دفتر الجدولات: يُسجَّل يومها البيع/الدين بنوع الدفع) — false = من البوّابة مباشرةً (لا مال عندنا).
  final bool ours;
  final NationalPayType? payType;
  final num? price;

  /// الخادم لم يتأكّد بعد أنّ البوّابة سجّلته (ردٌّ ضاع) — يُقال للوكيل.
  final bool unconfirmed;

  static NationalPendingPlan? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _int(raw['profile_id']);
    final name = _str(raw['profile_name']);
    if ((id == null || id <= 0) && name.isEmpty) return null;
    return NationalPendingPlan(
      profileId: (id != null && id > 0) ? id : null,
      profileName: name,
      startsAt: _str(raw['starts_at'] ?? raw['due_date']),
      ours: raw['ours'] == true,
      payType: NationalPayType.fromWire(raw['payment_type']),
      price: _num(raw['price']),
      unconfirmed: raw['unconfirmed'] == true,
    );
  }
}

/// `paid_change` من ردّ `/profile-change` — وجوده يعني أنّ المزوّد وطنيٌّ بخادمٍ يعرف التغيير المدفوع.
class NationalPlanChange {
  const NationalPlanChange({
    required this.scheduleOn,
    this.active,
    this.instantNote,
    this.pending,
    this.pendingUnreadable = false,
  });

  /// «عند الانتهاء» مفتوحٌ لحساب الوكيل (مفتاح `watani_plansched`) — مطفأٌ ⇒ «حالاً» وحدها.
  final bool scheduleOn;

  /// فعّالٌ الآن بحكم البوّابة — null = لا نعرف.
  final bool? active;

  /// ما يجري مع «حالاً» بكلام الخادم (الأيّام الباقية تضيع للفعّال).
  final String? instantNote;
  final NationalPendingPlan? pending;

  /// تعذّرت قراءة المجدول من البوّابة الآن — إن كان له مجدولٌ فالبوّابة ترفض جدولة غيره.
  final bool pendingUnreadable;

  /// «متى؟» يُسأل: المفتاح مفتوح والمشترك فعّال (المنتهي «حالاً» وحدها — لا أيّام تضيع).
  bool get offersSchedule => scheduleOn && active == true;

  static NationalPlanChange? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final note = _str(raw['instant_note']);
    return NationalPlanChange(
      scheduleOn: raw['schedule_on'] == true,
      active: _flag(raw['active']),
      instantNote: note.isEmpty ? null : note,
      pending: NationalPendingPlan.tryParse(raw['pending']),
      pendingUnreadable: raw['pending_unreadable'] == true,
    );
  }

  NationalPlanChange withPending(NationalPendingPlan? p) => NationalPlanChange(
        scheduleOn: scheduleOn,
        active: active,
        instantNote: instantNote,
        pending: p,
        pendingUnreadable: p == null ? pendingUnreadable : false,
      );
}

/// حال «تغيير الباقة» للمشترك الوطنيّ كما يردّه `/profile-change`: الباقة الآن، والمجدول، و`paid_change`.
class NationalPlanState {
  const NationalPlanState({this.profileId, this.profileName = '', this.expiration = '', this.paid});

  /// الباقة الآن عند البوّابة — أحدث من صفّ القائمة.
  final int? profileId;
  final String profileName;
  final String expiration;

  /// null = الخادم لم يرسل `paid_change` (تعذّرت قراءته عنده) ⇒ لا تغيير من هنا؛ «تفعيل» يغيّرها «حالاً».
  final NationalPlanChange? paid;

  static NationalPlanState fromProfileChange(Map<String, dynamic> data) {
    final pid = _int(data['profile_id']);
    return NationalPlanState(
      profileId: (pid != null && pid > 0) ? pid : null,
      profileName: _str(data['profile_name']),
      expiration: _str(data['expiration']),
      paid: NationalPlanChange.tryParse(data['paid_change']),
    );
  }

  NationalPlanState withPending(NationalPendingPlan? p) => NationalPlanState(
        profileId: profileId,
        profileName: profileName,
        expiration: expiration,
        paid: paid?.withPending(p),
      );
}

/// معاينة «عند الانتهاء» من الخادم: الموعدان والسعر والكلفة (الكلفة مخفيّة عن موظّفٍ لا يرى المحفظة) ورصيد المحفظة.
class NationalPlanQuote {
  const NationalPlanQuote({
    required this.startsAt,
    required this.newExpiration,
    required this.price,
    this.discount = 0,
    this.cost,
    this.balanceLow = false,
    this.defaultPayType = NationalPayType.debt,
  });

  final String startsAt;
  final String newExpiration;
  final num price;
  final num discount;
  final num? cost;
  final bool balanceLow;
  final NationalPayType defaultPayType;

  static NationalPlanQuote? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final price = _num(raw['price']);
    if (price == null || price <= 0) return null;
    return NationalPlanQuote(
      startsAt: _str(raw['starts_at']),
      newExpiration: _str(raw['new_expiration']),
      price: price,
      discount: _num(raw['discount_amount']) ?? 0,
      cost: _num(raw['cost']),
      balanceLow: raw['balance_low'] == true,
      defaultPayType: NationalPayType.fromWire(raw['default_payment_type']) ?? NationalPayType.debt,
    );
  }
}
