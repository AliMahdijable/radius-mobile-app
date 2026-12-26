import 'dart:async';

import 'order_rules.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الترتيب بالنقر» — المرحلة ٤ (المالك ٢٤ نوفمبر: «تمام ابدي ببيهن»): الموظّفون، المبيعات وموادّها، الكارتات (الباقات والسلاسل)،
/// أرشيف الوصولات، تذاكر المشتركين، طلبات التفعيل — بطاقاتٌ وقوائم ⇒ «رتّب حسب» (RpSortChips). الحقول ومفاتيحها وأسماؤها واتّجاه
/// أوّل نقرة ومفاتيح الحفظ نفسها بالموقع (client-v2 lib/list-sorts.ts) حرفاً. ما يصل «الأحدث أوّلاً» (المبيعات، الوصولات) حقله
/// «التاريخ» طبيعيّ ([OrderPrefs.load] بافتراضه)، وغيره ثلاث نقرات ([nextTriOrder]). ما يُقرأ صفحةً صفحة يُجلب كلّه قبل ترتيبه.

/// الترتيب غير الافتراضيّ لقائمةٍ تُقرأ صفحةً صفحة يحتاجها كلّها: تُجلب صفحاتها حتى هذا الحدّ، وفوقه سطرٌ يقول «أوّل …».
const int sortAllCap = 1000;

/// المتّصل الآن قبل أيّ «آخر ظهور» — كالموقع (Number.MAX_SAFE_INTEGER).
const int _onlineNow = 9007199254740991;

// ─── الموظّفون ───

/// كلّ الحقول — لقراءة المحفوظ؛ والظاهر منها ما تعرضه البطاقة ([empSortShown]).
List<OrderField> get empSort => _empSortTl.value;
final _empSortTl = TlMemo(() => <OrderField>[
  OrderField('name', tl('الاسم'), OrderKind.text),
  OrderField('seen', tl('آخر دخول'), OrderKind.date),
  OrderField('ops', tl('عمليّات اليوم'), OrderKind.number),
  OrderField('owes', tl('عليه'), OrderKind.number),
  OrderField('created', tl('تاريخ الإضافة'), OrderKind.date),
]);

OrderField get _empSeenLive => _empSeenLiveTl.value;
final _empSeenLiveTl = TlMemo(() => OrderField('seen', tl('آخر ظهور'), OrderKind.date));

/// حقول البطاقة: «آخر ظهور» و«عمليّات اليوم» حين «الموظف المتّصل الآن» مفتوح (وإلّا «آخر دخول»)، و«عليه» مع «حساب الموظف».
List<OrderField> empSortShown({required bool presence, required bool ledger}) {
  final out = <OrderField>[];
  for (final f in empSort) {
    if (f.key == 'seen') {
      out.add(presence ? _empSeenLive : f);
    } else if (f.key == 'ops') {
      if (presence) out.add(f);
    } else if (f.key == 'owes') {
      if (ledger) out.add(f);
    } else {
      out.add(f);
    }
  }
  return out;
}

/// حال موظّفٍ من «المتّصل الآن» للترتيب.
typedef EmpPresence = ({bool online, DateTime? lastSeenAt, int? opsToday});

/// قيمة موظّفٍ كما تعرضه بطاقته: المتّصل الآن قبل أيّ «آخر ظهور»، ومن لم يدخل و«عليه» صفراً «—» آخراً. [presence] غائب ⇒ «آخر دخول».
Object? empSortValue(
  String key, {
  required String username,
  String? fullName,
  String? lastLoginAt,
  String? createdAt,
  EmpPresence? presence,
  num? owes,
}) {
  switch (key) {
    case 'name':
      final n = (fullName ?? '').trim();
      return n.isNotEmpty ? n : username;
    case 'seen':
      final p = presence;
      if (p != null) return p.online ? _onlineNow : p.lastSeenAt;
      return lastLoginAt;
    case 'ops':
      return presence?.opsToday;
    case 'owes':
      return owes != null && owes > 0 ? owes : null;
    case 'created':
      return createdAt;
  }
  return null;
}

// ─── المبيعات وموادّها ───

/// «التاريخ» طبيعيّ: القائمة تصل الأحدث أوّلاً ⇒ الافتراض كما كان حرفاً، و«الأقدم» عكسها.
List<OrderField> get saleSort => _saleSortTl.value;
final _saleSortTl = TlMemo(() => <OrderField>[
  OrderField('date', tl('التاريخ'), OrderKind.date, natural: OrderDir.desc),
  OrderField('total', tl('المبلغ'), OrderKind.number),
  OrderField('profit', tl('الربح'), OrderKind.number),
  OrderField('customer', tl('الزبون'), OrderKind.text),
]);
const saleSortDefault = OrderValue('date', OrderDir.desc);

/// كما يعرضه السطر: الملغى والفاشل بلا ربح («—» آخراً)، والزبون باسمه أو يوزره (بلاهما آخراً).
Object? saleSortValue(String key, {required String status, required num total, required num profit, String? customerName, String? username}) {
  switch (key) {
    case 'total':
      return total;
    case 'profit':
      return status == 'void' || status == 'failed' ? null : profit;
    case 'customer':
      final n = (customerName ?? '').trim();
      return n.isNotEmpty ? n : username;
  }
  return null;
}

List<OrderField> get itemSort => _itemSortTl.value;
final _itemSortTl = TlMemo(() => <OrderField>[
  OrderField('name', tl('الاسم'), OrderKind.text),
  // أوّل نقرة الأقلّ كمّيّةً — النافد أوّلاً (ما يُشترى)، والثانية الأكثر
  OrderField('qty', tl('الكمّيّة'), OrderKind.number, first: OrderDir.asc),
  OrderField('price', tl('سعر البيع'), OrderKind.number),
  OrderField('value', tl('قيمة المخزون'), OrderKind.number),
]);

Object? itemSortValue(String key, {required String name, required num qty, required num salePrice, required num stockValue}) =>
    switch (key) {
      'name' => name,
      'qty' => qty,
      'price' => salePrice > 0 ? salePrice : null,
      'value' => stockValue,
      _ => null,
    };

// ─── الكارتات ───

List<OrderField> get cardStockSort => _cardStockSortTl.value;
final _cardStockSortTl = TlMemo(() => <OrderField>[
  OrderField('name', tl('الباقة'), OrderKind.text),
  OrderField('remaining', tl('المتبقّي'), OrderKind.number),
  OrderField('used', tl('المستعمل'), OrderKind.number),
  OrderField('value', tl('القيمة'), OrderKind.number),
]);

Object? cardStockSortValue(String key, {required String? name, required num remaining, required num used, required num value}) =>
    switch (key) {
      'name' => name,
      'remaining' => remaining,
      'used' => used,
      'value' => value > 0 ? value : null,
      _ => null,
    };

List<OrderField> get cardSeriesSort => _cardSeriesSortTl.value;
final _cardSeriesSortTl = TlMemo(() => <OrderField>[
  OrderField('series', tl('السلسلة'), OrderKind.text),
  OrderField('name', tl('الباقة'), OrderKind.text),
  OrderField('remaining', tl('المتبقّي'), OrderKind.number),
  OrderField('created', tl('تاريخ الإنشاء'), OrderKind.date),
  // أوّل نقرة الأقرب انتهاءً
  OrderField('expiry', tl('الانتهاء'), OrderKind.date, first: OrderDir.asc),
]);

/// حقلا التاريخين حين تحملهما سلسلةٌ واحدةٌ على الأقلّ — ساسٌ لا يرسلهما ⇒ لا رقاقة بلا أثر.
List<OrderField> cardSeriesShown({required bool created, required bool expiry}) => [
      for (final f in cardSeriesSort)
        if ((f.key != 'created' || created) && (f.key != 'expiry' || expiry)) f,
    ];

Object? cardSeriesSortValue(String key, {required String series, String? name, required num remaining, String? createdAt, String? expiration}) =>
    switch (key) {
      'series' => series,
      'name' => (name ?? '').isEmpty ? null : name,
      'remaining' => remaining,
      'created' => (createdAt ?? '').isEmpty ? null : createdAt,
      'expiry' => (expiration ?? '').isEmpty ? null : expiration,
      _ => null,
    };

// ─── أرشيف الوصولات ───

/// «التاريخ» طبيعيّ: الأرشيف يصل الأحدث أوّلاً صفحةً صفحة.
List<OrderField> get receiptSort => _receiptSortTl.value;
final _receiptSortTl = TlMemo(() => <OrderField>[
  OrderField('date', tl('التاريخ'), OrderKind.date, natural: OrderDir.desc),
  OrderField('amount', tl('المبلغ'), OrderKind.number),
  OrderField('name', tl('المشترك'), OrderKind.text),
  OrderField('no', tl('رقم الوصل'), OrderKind.number),
]);
const receiptSortDefault = OrderValue('date', OrderDir.desc);

/// [name] الاسم المعروض (من قائمة المشتركين) — بلا اسمٍ ⇒ اليوزر؛ وما لم يُطبع بلا رقم («—» آخراً).
Object? receiptSortValue(String key, {num? amount, String? username, int? receiptNo, required String name}) {
  switch (key) {
    case 'amount':
      return amount;
    case 'name':
      final n = name.trim();
      return n.isNotEmpty ? n : username;
    case 'no':
      return receiptNo;
  }
  return null;
}

// ─── تذاكر المشتركين ───

/// الافتراض كما يصل (غير المقروءة أوّلاً ثمّ الأحدث نشاطاً) ⇒ ثلاث نقرات.
List<OrderField> get ticketSort => _ticketSortTl.value;
final _ticketSortTl = TlMemo(() => <OrderField>[
  OrderField('activity', tl('آخر نشاط'), OrderKind.date),
  OrderField('opened', tl('تاريخ الفتح'), OrderKind.date),
  OrderField('name', tl('المشترك'), OrderKind.text),
]);

Object? ticketSortValue(String key, {DateTime? lastActivityAt, DateTime? createdAt, String? name, String? username}) {
  switch (key) {
    case 'activity':
      return lastActivityAt ?? createdAt;
    case 'opened':
      return createdAt;
    case 'name':
      final n = (name ?? '').trim();
      return n.isNotEmpty ? n : username;
  }
  return null;
}

// ─── طلبات التفعيل ───

/// الافتراض كما تعرضه الصفحة («بانتظارك» أوّلاً ثمّ المقبولة، الأحدث في كلٍّ) ⇒ ثلاث نقرات.
List<OrderField> get renewSort => _renewSortTl.value;
final _renewSortTl = TlMemo(() => <OrderField>[
  OrderField('date', tl('تاريخ الطلب'), OrderKind.date),
  OrderField('name', tl('المشترك'), OrderKind.text),
  OrderField('amount', tl('المبلغ'), OrderKind.number),
]);

Object? renewSortValue(String key, {DateTime? createdAt, String? name, String? username, num? amount}) {
  switch (key) {
    case 'date':
      return createdAt;
    case 'name':
      final n = (name ?? '').trim();
      return n.isNotEmpty ? n : username;
    case 'amount':
      return amount != null && amount > 0 ? amount : null;
  }
  return null;
}

// ─── مدراء ايرث لنك (حساباتك التابعة) — لكلّ الشركات (٢٤ نوفمبر: «كملو كلشي اريد نسخه كامل لكل الشركات»)، والموقع EL_MGR_SORT ───

List<OrderField> get elMgrSort => _elMgrSortTl.value;
final _elMgrSortTl = TlMemo(() => <OrderField>[
  OrderField('name', tl('المدير'), OrderKind.text),
  OrderField('debt', tl('ديون أخرى'), OrderKind.number),
  OrderField('topup', tl('آخر شحن'), OrderKind.date),
]);

/// كما يعرضه السطر: «ديون أخرى» صفراً «لا شيء» ومن لم يُشحن بعد «—» آخراً.
Object? elMgrSortValue(String key, {required String name, required num otherDebt, DateTime? lastTopupAt}) => switch (key) {
      'name' => name,
      'debt' => otherDebt > 0 ? otherDebt : null,
      'topup' => lastTopupAt,
      _ => null,
    };

/// نقرة حقلٍ بثلاث حالات بقائمة [fields] كاملةً (المخفيّ منها يُهمل) ⇒ الترتيب الجديد، ويُحفظ بمفتاح القائمة.
OrderValue? pickTri(String list, OrderValue? cur, List<OrderField> fields, String key) {
  OrderField? f;
  for (final x in fields) {
    if (x.key == key) f = x;
  }
  if (f == null) return cur;
  final next = nextTriOrder(cur, f);
  unawaited(OrderPrefs.saveTri(OrderPrefs.listKey(list), next));
  return next;
}

/// نقرة حقلٍ في قائمةٍ «التاريخ» فيها طبيعيّ (useSort بالموقع) ⇒ الترتيب الجديد، ويُحفظ.
OrderValue pickOrder(String list, OrderValue cur, List<OrderField> fields, String key) {
  OrderField? f;
  for (final x in fields) {
    if (x.key == key) f = x;
  }
  if (f == null) return cur;
  final next = nextOrder(cur, f);
  unawaited(OrderPrefs.save(OrderPrefs.listKey(list), next));
  return next;
}

// ═══ «رتّب حسب» لقوائم البوّابات (٢٤ نوفمبر — المالك: «اي طبعا كلها رتبها») — كالموقع (lib/list-sorts.ts) حرفاً ═══
// تُرتَّب عند البوّابة (الخادم يمرّر ?sort&sort_dir): الحقول ما تقبله البوّابة لكلّ قائمة وحده، والأوّل ترتيب القائمة كما تصل؛
// «الأقدم أوّلاً» لحركات الوطنيّ يقلبه الخادم (البوّابة ترتّبها الأحدث وحده).
List<OrderField> get ftthTicketSort => _ftthTicketSortTl.value;
final _ftthTicketSortTl = TlMemo(() => <OrderField>[OrderField('date', tl('التاريخ'), OrderKind.date, natural: OrderDir.desc)]);
List<OrderField> get ftthRequestSort => _ftthRequestSortTl.value;
final _ftthRequestSortTl = TlMemo(() => <OrderField>[
  OrderField('date', tl('التاريخ'), OrderKind.date, natural: OrderDir.desc),
  OrderField('status', tl('الحالة'), OrderKind.text),
]);
List<OrderField> get ftthTaskSort => _ftthTaskSortTl.value;
final _ftthTaskSortTl = TlMemo(() => <OrderField>[
  OrderField('due', tl('الموعد'), OrderKind.date, natural: OrderDir.desc),
  OrderField('created', tl('تاريخ الإنشاء'), OrderKind.date),
]);
List<OrderField> get ftthSessionSort => _ftthSessionSortTl.value;
final _ftthSessionSortTl = TlMemo(() => <OrderField>[
  OrderField('username', tl('اليوزر'), OrderKind.text, natural: OrderDir.asc),
  OrderField('zone', tl('الزون'), OrderKind.text),
]);

/// حركات الوطنيّ وإيراداته: التاريخ وحده.
List<OrderField> get portalDateSort => _portalDateSortTl.value;
final _portalDateSortTl = TlMemo(() => <OrderField>[OrderField('date', tl('التاريخ'), OrderKind.date, natural: OrderDir.desc)]);

/// ترتيب كلّ قائمةٍ كما تصل من البوّابة — لا معاملات.
const portalSortInitial = <String, OrderValue>{
  'tickets': OrderValue('date', OrderDir.desc),
  'requests': OrderValue('date', OrderDir.desc),
  'tasks': OrderValue('due', OrderDir.desc),
  'sessions': OrderValue('username', OrderDir.asc),
  'date': OrderValue('date', OrderDir.desc),
};

/// ?sort&sort_dir للبوّابة — الافتراضيّ [initial] لا يرسل شيئاً (الطلب كما كان حرفاً).
({String? sort, String? dir}) portalSortArgs(OrderValue v, OrderValue initial) =>
    v == initial ? (sort: null, dir: null) : (sort: v.key, dir: v.dir == OrderDir.asc ? 'asc' : 'desc');

/// «فريقي»: البوّابة لا ترتّبه ⇒ عندنا على القائمة كاملة، بلا ترتيبٍ افتراضيّ (الثالثة ترجعها كما وصلت — كالمدراء).
List<OrderField> get ftthTeamSort => _ftthTeamSortTl.value;
final _ftthTeamSortTl = TlMemo(() => <OrderField>[
  OrderField('name', tl('الاسم'), OrderKind.text),
  OrderField('role', tl('الدور'), OrderKind.text),
  OrderField('limit', tl('حد المحفظة'), OrderKind.number),
  OrderField('login', tl('آخر دخول'), OrderKind.date),
]);

/// «غير محدود» أكبر حدٍّ ممكن؛ الوكيل الرئيسيّ (بلا حدٍّ معروض) آخراً بالاتّجاهين.
Object? ftthTeamSortValue(String key,
        {required String name, String? login, required String role, required bool isMain, bool? limited, num? walletLimit, String? lastLogin}) =>
    switch (key) {
      'name' => name.isNotEmpty ? name : login,
      'role' => role.isNotEmpty ? role : (isMain ? tl('الوكيل الرئيسيّ') : null),
      'limit' => limited == null ? null : (limited ? walletLimit : _onlineNow),
      'login' => lastLogin,
      _ => null,
    };

/// «تقارير الزونات»: القائمة كاملة عندنا وتصل الأكبر عدداً أوّلاً — الثالثة ترجعها كما وصلت.
List<OrderField> get zoneSubsSort => _zoneSubsSortTl.value;
final _zoneSubsSortTl = TlMemo(() => <OrderField>[
  OrderField('zone', tl('الزون'), OrderKind.text),
  OrderField('total', tl('الكلّ'), OrderKind.number),
  OrderField('active', tl('فعّال'), OrderKind.number),
  OrderField('expired', tl('منتهي'), OrderKind.number),
]);
List<OrderField> get zoneSessSort => _zoneSessSortTl.value;
final _zoneSessSortTl = TlMemo(() => <OrderField>[
  OrderField('zone', tl('الزون'), OrderKind.text),
  OrderField('online', tl('نشطة'), OrderKind.number),
  OrderField('offline', tl('غير نشطة'), OrderKind.number),
]);
Object? zoneSortValue(String key, {required String zone, int? total, int? active, int? expired, int? online, int? offline}) => switch (key) {
      'zone' => zone,
      'total' => total,
      'active' => active,
      'expired' => expired,
      'online' => online,
      'offline' => offline,
      _ => null,
    };
