/// Subscriber model — mirrors the fields v1 reads from
/// /api/subscribers/with-phones (backend) merged with SAS4 online data.
/// Only fields needed for the list+card view are required; the rest are
/// optional and filled in opportunistically.
class Subscriber {
  final String? idx;
  final String username;
  final String firstname;
  final String lastname;
  final String? phone;
  final String? mobile;
  final String? expiration;

  /// 2026-07-16: آخر اتصال — من SAS4 `last_online` field. backend يمرّرها
  /// في /api/v2/subscribers (server.js:9006). فارغة = SAS4 ما زوّدها.
  /// تُعرَض في subscriber_detail_screen للمشتركين غير المتّصلين.
  final String? lastOnline;

  /// آخر MAC اتّصل به المشترك — ما يعرضه كرت «غير متّصل» ليعرف المدير آخر
  /// جهاز (كالويب). ايرث لنك يرسله في صفّ القائمة (`callerID` عندها)؛ ومفاتيحه
  /// البديلة تُقرأ احتياطاً. SAS4 لا يرسله في القائمة ⇒ `null` كما كان.
  final String? lastMac;
  final int? remainingDays;

  /// ايرث لنك: هل تتغيّر الباقة الآن (canChangeAccount من ايرث لنك عبر الخادم: منتهٍ أو بقي يومٌ فأقلّ؛
  /// «More» لا تتغيّر أبداً). null = خادمٌ لا يرسله (SAS4/أقدم) ← لا قفل.
  final bool? canChangePackage;

  /// سبب منع تغيير الباقة كما يصوغه الخادم (يُعرض تحت حقل الباقة المقفول).
  final String? packageChangeNote;
  final String? notes;
  final bool hasDebtFlag;
  final double? debt;
  final String? profileName;
  final int? profileId;
  final String? parentUsername;

  /// ساس الوطني (FTTH — البصرة/الناصريّة، ١٩ نوفمبر): المنطقة والـFDT والـFAT من صفّ القائمة (`ftth_zone/fdt/fat` — صفوف ساسات
  /// الوطني وحدها) لفلاتر «تصفية القائمة». null لغيرها.
  final String? ftthZone;
  final String? ftthFdt;
  final String? ftthFat;

  /// SAS4-stored password — used to pre-fill the edit sheet so the
  /// admin can reveal/copy the current password before deciding to
  /// change it. null when the backend response didn't include it.
  final String? password;
  final bool isEnabled;
  final bool isOnlineFlag;
  /// IP الجلسة الجارية — يأتي من جدول المحاسبة ويزول بانتهاء الاتصال.
  final String? ipAddress;

  /// **الـIP الثابت المحجوز للمشترك** (SAS4 `framed_ip_address`).
  ///
  /// يختلف عن [ipAddress] اختلافاً جوهريّاً: هذا خاصّيّةٌ في حساب
  /// المشترك تبقى سواءٌ اتّصل أم لا، وذاك عنوانُ جلسةٍ عابرة.
  /// وكانا مدمجَين في حقلٍ واحد فيضيع الثابت مرّتين: تُخفيه الواجهة
  /// عن غير المتّصل، ويمحوه عنوانُ الجلسة عن المتّصل.
  final String? staticIp;

  final int? sessionTime;
  final int? downloadBytes;
  final int? uploadBytes;

  /// Device vendor / OUI string from SAS4 (e.g., 'Huawei', 'Mikrotik')
  /// — comes through /api/v2/online-users as `device`. Shown on the
  /// online row of the subscriber card so admins can see what hardware
  /// is connected at a glance.
  final String? deviceVendor;
  final double? discount;

  /// Sale price (user_price) for this subscriber's package. Filled by
  /// `enrichWithPackages` from the catalogue map — the with-phones
  /// endpoint doesn't carry it. null = unknown / no price loaded.
  final num? price;

  /// SAS4 daily_traffic_details — استهلاك يومي إجمالي (traffic + upload +
  /// download) بالبايت. الـbackend يمرّرها كما هي في حقل `daily_traffic`.
  /// شكلها عادة: { traffic: N, upload: N, download: N } لكن قد تكون null
  /// لو المشترك بلا جلسات في اليوم الحالي. مطلب المستخدم 2026-07-13.
  final int? dailyTrafficTotal;
  final int? dailyUpload;
  final int? dailyDownload;

  /// 2026-08-26: موقع GPS للمشترك — يُخزَّن في SAS4 field `address`
  /// بصيغة "gps:LAT,LNG". backend parses ويعيدها هنا. null = لم يُعيَّن.
  final double? latitude;
  final double? longitude;

  /// النصّ الخام لحقل `address` من SAS4 (لأغراض التصادم — نمنع الكتابة
  /// فوق نصّ يدوي كتبه المدير قبل تفعيل الميزة). إذا يبدأ بـ"gps:" فهو
  /// موقع نظيف؛ خلاف ذلك = نصّ قديم يجب تنظيفه من SAS4 أوّلاً.
  final String? addressRaw;

  /// «أسعار المشتركين»: للمشترك سعر بيعٍ ثابت سارٍ — [price] هو الثابت.
  /// يأتي من القائمة (`price_source: 'custom'`) لصفوف الثابت وحدها.
  final bool isFixedPrice;

  /// له سعرٌ ثابت لكنّ باقته تغيّرت: يُطبَّق الطبيعيّ، والتنبيه اختياريّ
  /// (قرار المستخدم ٢٠٢٦-١٠-٠١: «للتنبيه، مو إجباري»).
  final bool needsRepricing;

  /// السعر الطبيعي للباقة حين يسري الثابت — للعرض بجانبه.
  final num? basePackagePrice;

  /// 2026-10-12: حسابٌ لم يُفعَّل قطّ — بطاقةٌ فارغة أنشأها الخادم.
  /// backend يرسل `abandoned: true` في /api/v2/subscribers لهذه الصفوف.
  /// يُستثنى من عدّادات الداشبورد والقائمة الافتراضيّة، وله فلتر «مهمَل»
  /// خاصّ يعرضه وحده.
  final bool abandonedFlag;

  /// «كل الشركات»: مفتاح الشركة التي يُعرض تحتها الصفّ ويُنفَّذ منها (x-company-key) — null في الوضع العاديّ.
  /// كلّ نداءٍ يخصّ هذا المشترك يُغلَّف بـ`CompanyRoute.run(companyKey, …)`.
  final String? companyKey;

  /// «أيّام الدين» (٣٠ أكتوبر): وقت آخر حركةٍ زادت دين المشترك في دفتر رصيده — من الخادم على صفّ المدين وحده
  /// (`debt_since`، server/debtAge.js). null لغير المدين، أو لمدينٍ بلا حركةٍ مسجَّلة، أو لخادمٍ أقدم.
  final DateTime? debtSince;

  /// نوع تلك الحركة (`debt_kind`): activate · extend · sale · manual · opening («دين قديم»).
  final String? debtKind;

  // ⚠️ ليس `const`: الحقلان المحفوظان (`balanceAmount` · `parsedExpiration`)
  // حقلا `late final`، ولا يجتمعان مع باني ثابت. لا موضع في المشروع
  // ينشئ `const Subscriber(...)`، فالكلفة صفر.
  Subscriber({
    this.idx,
    required this.username,
    required this.firstname,
    required this.lastname,
    this.phone,
    this.mobile,
    this.expiration,
    this.lastOnline,
    this.lastMac,
    this.remainingDays,
    this.canChangePackage,
    this.packageChangeNote,
    this.notes,
    this.hasDebtFlag = false,
    this.debt,
    this.profileName,
    this.profileId,
    this.parentUsername,
    this.ftthZone,
    this.ftthFdt,
    this.ftthFat,
    this.password,
    this.isEnabled = true,
    this.isOnlineFlag = false,
    this.ipAddress,
    this.staticIp,
    this.sessionTime,
    this.downloadBytes,
    this.uploadBytes,
    this.deviceVendor,
    this.discount,
    this.price,
    this.dailyTrafficTotal,
    this.dailyUpload,
    this.dailyDownload,
    this.latitude,
    this.longitude,
    this.addressRaw,
    this.isFixedPrice = false,
    this.needsRepricing = false,
    this.basePackagePrice,
    this.abandonedFlag = false,
    this.companyKey,
    this.debtSince,
    this.debtKind,
  });

  /// true فقط لو الـbackend أرجع إحداثيّات صالحة (parse من prefix gps:).
  bool get hasLocation => latitude != null && longitude != null;

  /// true = حقل address في SAS4 محتلّ بنصّ يدوي (بلا gps:) — يمنع
  /// تعيين موقع GPS جديد صامتاً. الـUI يعرض تحذيراً + رابط "احذف من SAS4".
  bool get hasManualAddressText {
    final raw = addressRaw?.trim() ?? '';
    if (raw.isEmpty) return false;
    return !raw.toLowerCase().startsWith('gps:');
  }

  String get fullName {
    final n = '$firstname $lastname'.trim();
    return n.isEmpty ? username : n;
  }

  String get displayPhone =>
      (phone?.isNotEmpty ?? false) ? phone! : (mobile ?? '');

  /// سعر بيع الباقة الأساسيّ (قبل خصم المشترك). لصاحب السعر الثابت نُعيد
  /// السعر الطبيعيّ للباقة لا الثابت — ليُعرَض الثابت منفصلاً. `null` حين
  /// لا يُعرَف السعر بعد (لم يُحمَّل كتالوج الباقات). يُغني عن حساب
  /// `_originalPrice` المكرَّر في شاشتَي الأسعار والخصومات.
  num? get packageSalePrice =>
      isFixedPrice ? (basePackagePrice ?? price) : price;

  /// سعر البيع بعد خصمٍ مقداره [discountAmount] — لا ينزل تحت الصفر.
  /// لخصومات المدير المُدارة خارج حقل [discount] (جدول الخصومات): تمرّر
  /// الشاشةُ مقدارَها الخاصّ فيبقى الرقم المعروض والشارة متّسقين. `null`
  /// حين لا يُعرَف سعر الباقة. يماثل منطق `Discount.effectivePrice`.
  num? saleAfter(num discountAmount) {
    final base = packageSalePrice;
    if (base == null) return null;
    final net = base - discountAmount;
    return net < 0 ? 0 : net;
  }

  /// «سعر البيع الحالي» الذي يدفعه المشترك فعلاً:
  ///   • صاحب سعرٍ ثابتٍ سارٍ: الثابت نفسه ([price]) — الخادم يُلغي الخصم معه.
  ///   • غيره: سعر الباقة ناقص خصمه ([discount])، ولا ينزل تحت الصفر.
  /// `null` حين لا يُعرَف سعر الباقة.
  num? get currentSalePrice =>
      (isFixedPrice && !needsRepricing) ? price : saleAfter(discount ?? 0);

  /// Signed amount from notes (negative = debt, positive = credit).
  ///
  /// ⚡ محفوظ لا محسوب في كلّ قراءة (تدقيق أداء 2026-08-31). كان جالباً
  /// عاديّاً، و`hasDebt`/`hasCredit`/`debtAbs` كلّها تمرّ به — فبناءٌ
  /// واحد لشاشة المشتركين كان يُعيد التحليل عشرات الآلاف من المرّات.
  ///
  /// آمن لأنّ كلّ مدخلاته (`notes` · `hasDebtFlag` · `debt`) حقول
  /// `final`: الكائن لا يتغيّر بعد إنشائه، والجلب الجديد يبني كائنات
  /// جديدة.
  late final double balanceAmount = _computeBalanceAmount();

  double _computeBalanceAmount() {
    final raw = notes?.trim() ?? '';
    if (raw.isEmpty) {
      // Fallback: backend's hasDebt + debt fields.
      if (hasDebtFlag && debt != null && debt! != 0) return -debt!.abs();
      return 0;
    }
    final cleaned = raw.replaceAll(',', '');
    final v = double.tryParse(cleaned) ?? 0;
    if (v.abs() < 1) return 0;
    return v;
  }

  bool get hasDebt => balanceAmount < 0;
  bool get hasCredit => balanceAmount > 0;
  double get debtAbs => balanceAmount.abs();

  /// Parsed expiration date — null when SAS4 sent an unparseable value.
  /// Mirrors v1's SubscriberModel._parsedExpiration so the date-based
  /// predicates below behave identically to v1.
  ///
  /// ⚡ محفوظ كـ`balanceAmount` وللسبب نفسه: `isExpired` و`isNearExpiry`
  /// و`isActive` ومُقارِن الفرز كلّها تمرّ به، فكان `DateTime.tryParse`
  /// أثقل عمل في الشاشة كلّها. و`late` يحفظ `null` أيضاً — فالقيم
  /// غير القابلة للتحليل لا تُعاد محاولتها في كلّ إطار.
  late final DateTime? parsedExpiration = _computeParsedExpiration();

  DateTime? _computeParsedExpiration() {
    final raw = expiration;
    if (raw == null || raw.trim().isEmpty) return null;
    final t = raw.trim();
    return DateTime.tryParse(t) ?? DateTime.tryParse(t.split(' ').first);
  }

  /// Matches v1: prefer the parsed date (so we catch expirations that
  /// happen mid-day); fall back to remainingDays for rows missing a
  /// date string.
  bool get isExpired {
    final exp = parsedExpiration;
    if (exp != null) return exp.isBefore(DateTime.now());
    final d = remainingDays;
    return d != null && d < 0;
  }

  /// v1 rule: 'قارب الانتهاء' is 1..3 days remaining (NOT 0 — 0 means
  /// it expires today, which v1 treats as expired-or-about-to-expire).
  /// When we have a parsed date we measure actual hours instead, so a
  /// sub that expires in 2 days at 3pm is included.
  bool get isNearExpiry {
    final exp = parsedExpiration;
    if (exp != null) {
      // نداء واحد لا اثنان: القيمتان يجب أن تُقاسا على اللحظة نفسها،
      // وإلّا أمكن لاشتراك أن يكون «غير منتهٍ» و«باقٍ له -1 يوم» معاً.
      final now = DateTime.now();
      if (exp.isBefore(now)) return false;
      return exp.difference(now).inDays <= 3;
    }
    final d = remainingDays;
    return d != null && d >= 1 && d <= 3;
  }

  /// v1 says: active = not-expired. Disabled subscribers are NOT
  /// excluded from this count — they have a separate 'disabled' filter.
  bool get isActive => !isExpired;

  bool get isDisabled => !isEnabled;
  bool get isOnline => isOnlineFlag;

  /// v1: offline = (not online) AND (not expired). Disabled subscribers
  /// are counted as offline here (their own filter shows them separately).
  bool get isOffline => !isOnline && !isExpired;

  /// حسابٌ مهمَل: لم يُفعَّل قطّ. نثق براية الخادم أوّلاً، ثمّ نسقط على
  /// استدلالٍ محلّيّ (بلا باقة ولا انتهاء ولا أيّامٍ باقية) لخوادم قديمة
  /// لا ترسل `abandoned`. يُستثنى من العدّ والقائمة وله فلترٌ خاصّ.
  bool get isAbandoned =>
      abandonedFlag ||
      ((profileName == null || profileName!.trim().isEmpty) &&
          (expiration == null || expiration!.trim().isEmpty) &&
          remainingDays == null);

  factory Subscriber.fromJson(Map<String, dynamic> j) {
    int? toInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v.toString());
    }

    double? toDouble(dynamic v) {
      if (v == null) return null;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString().replaceAll(',', ''));
    }

    // SAS4 يرسل «0.0.0.0» أو نصّاً فارغاً حين لا IP ثابت — وكلاهما
    // «لا شيء» لا عنوان، فعرضه يكذب على من يقرأ الكرت.
    String? blankToNull(String? v) {
      final t = v?.trim() ?? '';
      if (t.isEmpty || t == '0.0.0.0' || t.toLowerCase() == 'null') return null;
      return t;
    }

    bool toBool(dynamic v, {bool dflt = false}) {
      if (v == null) return dflt;
      if (v is bool) return v;
      if (v is num) return v != 0;
      final s = v.toString().toLowerCase();
      return s == '1' || s == 'true' || s == 'yes';
    }

    // SAS4 returns `profile_details: { id, name }` on each subscriber.
    // Read that first (matches v1 model), then fall back to the flat
    // fields the column-list query returns.
    final pd = j['profile_details'];
    final pdName = pd is Map ? pd['name'] : null;
    final pdId = pd is Map ? pd['id'] : null;

    // Match v1's SubscriberModel.fromJson exactly:
    // `(json['id'] ?? json['idx'])?.toString()`. The user's diagnostic
    // log of with-phones returned neither key — suggests SAS4 isn't
    // honoring our `idx` column request for some tree shapes. We log
    // the raw row at the API layer so we can see what IS there.
    final idRaw = j['id'] ?? j['idx'];
    return Subscriber(
      idx: idRaw?.toString(),
      // .trim() — دفاع أمامي: SAS4 قد يعطي username مع مسافة زائدة
      // (حادثة ame@rezz 2026-07-13). backend يُنقّي منها الآن كذلك،
      // هذا layer إضافي في حال أي مسار جديد يمرّر raw JSON.
      username: (j['username'] ?? '').toString().trim(),
      firstname: (j['firstname'] ?? '').toString(),
      lastname: (j['lastname'] ?? '').toString(),
      phone: j['phone']?.toString(),
      mobile: j['mobile']?.toString(),
      expiration: j['expiration']?.toString(),
      lastOnline: j['last_online']?.toString(),
      lastMac: blankToNull(j['last_mac']?.toString()) ??
          blankToNull(j['mac']?.toString()) ??
          blankToNull(j['caller_id']?.toString()) ??
          blankToNull(j['callingstationid']?.toString()),
      remainingDays: toInt(j['remaining_days'] ?? j['daysRemaining']),
      canChangePackage: j['can_change_package'] is bool ? j['can_change_package'] as bool : null,
      packageChangeNote: j['package_change_note']?.toString(),
      notes: j['notes']?.toString() ?? j['comments']?.toString(),
      hasDebtFlag: toBool(j['hasDebt']),
      debt: toDouble(j['debt']),
      profileName: pdName?.toString() ??
          j['profile_name']?.toString() ??
          j['profileName']?.toString() ??
          j['name']?.toString() ??
          j['package_name']?.toString(),
      profileId: toInt(pdId ?? j['profile_id'] ?? j['profileId']),
      parentUsername:
          j['parent_username']?.toString() ?? j['parentUsername']?.toString(),
      ftthZone: _ftthStr(j['ftth_zone']),
      ftthFdt: _ftthStr(j['ftth_fdt']),
      ftthFat: _ftthStr(j['ftth_fat']),
      password: j['password']?.toString(),
      isEnabled: toBool(j['enabled'] ?? j['isEnabled'], dflt: true),
      // Mirror v1's exact online-flag read (subscribers_provider.dart:455-458):
      //   isOnline = online_status==1 || is_online IN [true, 1, '1']
      // SAS4 surfaces both names on /index/user — accept either.
      isOnlineFlag: j['online_status'] == 1 ||
          j['online_status'] == '1' ||
          j['is_online'] == true ||
          j['is_online'] == 1 ||
          j['is_online'] == '1' ||
          j['isOnline'] == true,
      ipAddress: j['ip']?.toString() ??
          j['framedipaddress']?.toString() ??
          j['framed_ip_address']?.toString() ??
          j['ipAddress']?.toString(),
      // ⚠️ من `framed_ip_address` وحدها — **لا** من `ip`. الأخيرة
      // عنوانُ الجلسة في مسار المتّصلين، ولو قرأناها هنا لصار
      // «الثابت» يتغيّر مع كلّ اتّصال وهو نقيض معناه.
      // ⚠️ `??` تتخطّى null لا النصّ الفارغ: حقلٌ يصل `''` كان يحجب
      // الحقول التي بعده. لذلك يُنظَّف كلٌّ على حدة ثمّ يُختار أوّل
      // ما بقي. و`static_ip` أوّلاً لأنّه حقل SAS4 الصريح للعنوان
      // المحجوز، و`framed_ip_address` احتياطٌ بعده.
      staticIp: blankToNull(j['static_ip']?.toString()) ??
          blankToNull(j['framed_ip_address']?.toString()) ??
          blankToNull(j['staticIp']?.toString()),
      sessionTime: toInt(j['session_time'] ?? j['sessionTime']),
      downloadBytes: toInt(j['download'] ?? j['downloadBytes']),
      uploadBytes: toInt(j['upload'] ?? j['uploadBytes']),
      discount: toDouble(j['discount']),
      // سعر البيع للباقة. يختلف اسم الحقل بحسب المسار:
      //   • /api/subscribers/with-phones → user_price
      //   • /api/v2/subscribers (مسار التطبيق) → package_price
      // نقرأ الاثنين (وبدائلهما) حتى يظهر السعر على الكارت في الحالتين —
      // وهو جوهريٌّ للساسات العراقيّة حيث السعر محلّيّ (package_prices).
      price: toDouble(j['user_price']) ??
          toDouble(j['package_price']) ??
          toDouble(j['sale_price']) ??
          toDouble(j['price']),
      // 2026-07-13: daily_traffic_details يمرّه backend كـdaily_traffic.
      // شكل السجل: { traffic: N, upload: N, download: N } من SAS4.
      dailyTrafficTotal: toInt(
          (j['daily_traffic'] is Map ? j['daily_traffic']['traffic'] : null)),
      dailyUpload: toInt(
          (j['daily_traffic'] is Map ? j['daily_traffic']['upload'] : null)),
      dailyDownload: toInt(
          (j['daily_traffic'] is Map ? j['daily_traffic']['download'] : null)),
      latitude: toDouble(j['latitude']),
      longitude: toDouble(j['longitude']),
      addressRaw: j['address_raw']?.toString(),
      isFixedPrice: j['price_source'] == 'custom',
      needsRepricing: j['price_needs_repricing'] == true,
      basePackagePrice: toDouble(j['base_package_price']),
      abandonedFlag: toBool(j['abandoned']),
      debtSince: DateTime.tryParse(j['debt_since']?.toString() ?? '')?.toLocal(),
      debtKind: blankToNull(j['debt_kind']?.toString()),
    );
  }

  /// Returns a copy with profileName + price filled in from the
  /// packages catalogue map. Mirrors v1's `_enrichWithPackage` —
  /// matches by profileId, leaves the row untouched when there's no
  /// match. We always re-apply the price even if profileName is set,
  /// because the price comes from priceList (sub-reseller info) which
  /// isn't part of the with-phones row.
  /// الصفّ نفسه مربوطاً بشركته («كل الشركات»).
  Subscriber withCompany(String? key) => key == companyKey
      ? this
      : Subscriber(
          idx: idx,
          username: username,
          firstname: firstname,
          lastname: lastname,
          phone: phone,
          mobile: mobile,
          expiration: expiration,
          lastOnline: lastOnline,
          lastMac: lastMac,
          remainingDays: remainingDays,
          canChangePackage: canChangePackage,
          packageChangeNote: packageChangeNote,
          notes: notes,
          hasDebtFlag: hasDebtFlag,
          debt: debt,
          profileName: profileName,
          profileId: profileId,
          parentUsername: parentUsername,
          ftthZone: ftthZone,
          ftthFdt: ftthFdt,
          ftthFat: ftthFat,
          password: password,
          isEnabled: isEnabled,
          isOnlineFlag: isOnlineFlag,
          ipAddress: ipAddress,
          staticIp: staticIp,
          sessionTime: sessionTime,
          downloadBytes: downloadBytes,
          uploadBytes: uploadBytes,
          deviceVendor: deviceVendor,
          discount: discount,
          price: price,
          dailyTrafficTotal: dailyTrafficTotal,
          dailyUpload: dailyUpload,
          dailyDownload: dailyDownload,
          latitude: latitude,
          longitude: longitude,
          addressRaw: addressRaw,
          isFixedPrice: isFixedPrice,
          needsRepricing: needsRepricing,
          basePackagePrice: basePackagePrice,
          abandonedFlag: abandonedFlag,
          companyKey: key,
          debtSince: debtSince,
          debtKind: debtKind,
        );

  Subscriber enrichWithPackages(Map<String, PackageInfo> packagesById) {
    if (profileId == null) return this;
    final found = packagesById[profileId.toString()];
    if (found == null) return this;
    final newName = (profileName == null || profileName!.isEmpty)
        ? found.name
        : profileName;
    final newPrice = price ?? found.price;
    if (newName == profileName && newPrice == price) return this;
    return Subscriber(
      idx: idx,
      username: username,
      firstname: firstname,
      lastname: lastname,
      phone: phone,
      mobile: mobile,
      expiration: expiration,
      lastOnline: lastOnline,
      lastMac: lastMac,
      remainingDays: remainingDays,
      canChangePackage: canChangePackage,
      packageChangeNote: packageChangeNote,
      notes: notes,
      hasDebtFlag: hasDebtFlag,
      debt: debt,
      profileName: newName,
      profileId: profileId,
      parentUsername: parentUsername,
      ftthZone: ftthZone,
      ftthFdt: ftthFdt,
      ftthFat: ftthFat,
      password: password,
      isEnabled: isEnabled,
      isOnlineFlag: isOnlineFlag,
      ipAddress: ipAddress,
      staticIp: staticIp,
      sessionTime: sessionTime,
      downloadBytes: downloadBytes,
      uploadBytes: uploadBytes,
      discount: discount,
      price: newPrice,
      dailyTrafficTotal: dailyTrafficTotal,
      dailyUpload: dailyUpload,
      dailyDownload: dailyDownload,
      latitude: latitude,
      longitude: longitude,
      addressRaw: addressRaw,
      isFixedPrice: isFixedPrice,
      needsRepricing: needsRepricing,
      basePackagePrice: basePackagePrice,
      abandonedFlag: abandonedFlag,
      companyKey: companyKey,
      debtSince: debtSince,
      debtKind: debtKind,
    );
  }

  Subscriber copyWithOnline({
    required bool online,
    String? ip,
    int? session,
    int? dl,
    int? ul,
    String? device,
    String? mac,
  }) {
    return Subscriber(
      idx: idx,
      username: username,
      firstname: firstname,
      lastname: lastname,
      phone: phone,
      mobile: mobile,
      expiration: expiration,
      lastOnline: lastOnline,
      // ماك الجلسة الحيّة (online-users) — كان يُجلب ويُرمى، فيبقى عمود الماك فارغاً للمتّصل (٢٩ أكتوبر).
      lastMac: (mac != null && mac.trim().isNotEmpty) ? mac.trim() : lastMac,
      remainingDays: remainingDays,
      canChangePackage: canChangePackage,
      packageChangeNote: packageChangeNote,
      notes: notes,
      hasDebtFlag: hasDebtFlag,
      debt: debt,
      profileName: profileName,
      profileId: profileId,
      parentUsername: parentUsername,
      ftthZone: ftthZone,
      ftthFdt: ftthFdt,
      ftthFat: ftthFat,
      password: password,
      isEnabled: isEnabled,
      isOnlineFlag: online,
      ipAddress: ip ?? ipAddress,
      // الجلسة لا تمسّ الثابت — هذا بيت الداء الذي نُصلحه.
      staticIp: staticIp,
      sessionTime: session ?? sessionTime,
      downloadBytes: dl ?? downloadBytes,
      uploadBytes: ul ?? uploadBytes,
      deviceVendor: device ?? deviceVendor,
      discount: discount,
      price: price,
      dailyTrafficTotal: dailyTrafficTotal,
      dailyUpload: dailyUpload,
      dailyDownload: dailyDownload,
      latitude: latitude,
      longitude: longitude,
      addressRaw: addressRaw,
      isFixedPrice: isFixedPrice,
      needsRepricing: needsRepricing,
      basePackagePrice: basePackagePrice,
      abandonedFlag: abandonedFlag,
      companyKey: companyKey,
      debtSince: debtSince,
      debtKind: debtKind,
    );
  }

  /// 2026-08-26: نُسخة مع موقع GPS مُحدَّث — بعد PATCH ناجح، نُطبّقها
  /// محلياً حتى الكارت + شاشة التفاصيل تتحدّث بدون انتظار refetch.
  Subscriber copyWithLocation(
      {double? latitude, double? longitude, String? addressRaw}) {
    return Subscriber(
      idx: idx,
      username: username,
      firstname: firstname,
      lastname: lastname,
      phone: phone,
      mobile: mobile,
      expiration: expiration,
      lastOnline: lastOnline,
      lastMac: lastMac,
      remainingDays: remainingDays,
      canChangePackage: canChangePackage,
      packageChangeNote: packageChangeNote,
      notes: notes,
      hasDebtFlag: hasDebtFlag,
      debt: debt,
      profileName: profileName,
      profileId: profileId,
      parentUsername: parentUsername,
      ftthZone: ftthZone,
      ftthFdt: ftthFdt,
      ftthFat: ftthFat,
      password: password,
      isEnabled: isEnabled,
      isOnlineFlag: isOnlineFlag,
      ipAddress: ipAddress,
      staticIp: staticIp,
      sessionTime: sessionTime,
      downloadBytes: downloadBytes,
      uploadBytes: uploadBytes,
      deviceVendor: deviceVendor,
      discount: discount,
      price: price,
      dailyTrafficTotal: dailyTrafficTotal,
      dailyUpload: dailyUpload,
      dailyDownload: dailyDownload,
      latitude: latitude,
      longitude: longitude,
      addressRaw: addressRaw ?? this.addressRaw,
      isFixedPrice: isFixedPrice,
      needsRepricing: needsRepricing,
      basePackagePrice: basePackagePrice,
      abandonedFlag: abandonedFlag,
      companyKey: companyKey,
      debtSince: debtSince,
      debtKind: debtKind,
    );
  }

  /// نسخةٌ للعرض بانتهاءٍ آخر (١٥ ديسمبر — «الفري بكل النظام»): يوزرٌ بقسم الفري يُعرَض بـ«مدفوع حتى» لا بانتهاء شركته البعيد. للعرض
  /// وحده (الكارت والهيرو) — لا تُمرَّر لعمليّة تقرأ الانتهاء (تغيير الباقة يرسله للساس).
  Subscriber copyWithExpiration(String? expiration, {int? remainingDays}) {
    return Subscriber(
      idx: idx,
      username: username,
      firstname: firstname,
      lastname: lastname,
      phone: phone,
      mobile: mobile,
      expiration: expiration,
      lastOnline: lastOnline,
      lastMac: lastMac,
      remainingDays: remainingDays,
      canChangePackage: canChangePackage,
      packageChangeNote: packageChangeNote,
      notes: notes,
      hasDebtFlag: hasDebtFlag,
      debt: debt,
      profileName: profileName,
      profileId: profileId,
      parentUsername: parentUsername,
      ftthZone: ftthZone,
      ftthFdt: ftthFdt,
      ftthFat: ftthFat,
      password: password,
      isEnabled: isEnabled,
      isOnlineFlag: isOnlineFlag,
      ipAddress: ipAddress,
      staticIp: staticIp,
      sessionTime: sessionTime,
      downloadBytes: downloadBytes,
      uploadBytes: uploadBytes,
      deviceVendor: deviceVendor,
      discount: discount,
      price: price,
      dailyTrafficTotal: dailyTrafficTotal,
      dailyUpload: dailyUpload,
      dailyDownload: dailyDownload,
      latitude: latitude,
      longitude: longitude,
      addressRaw: addressRaw,
      isFixedPrice: isFixedPrice,
      needsRepricing: needsRepricing,
      basePackagePrice: basePackagePrice,
      abandonedFlag: abandonedFlag,
      companyKey: companyKey,
      debtSince: debtSince,
      debtKind: debtKind,
    );
  }

  /// نسخةٌ برقمٍ أحدث (١٨ نوفمبر): رقم مشترك الوطني كما تقوله البوّابة الآن عند فتح لوحته
  /// (`SubscribersApi.freshContact`) — كلّ حقلٍ آخر كما هو.
  Subscriber copyWithPhone(String? phone) {
    return Subscriber(
      idx: idx,
      username: username,
      firstname: firstname,
      lastname: lastname,
      phone: phone,
      mobile: mobile,
      expiration: expiration,
      lastOnline: lastOnline,
      lastMac: lastMac,
      remainingDays: remainingDays,
      canChangePackage: canChangePackage,
      packageChangeNote: packageChangeNote,
      notes: notes,
      hasDebtFlag: hasDebtFlag,
      debt: debt,
      profileName: profileName,
      profileId: profileId,
      parentUsername: parentUsername,
      ftthZone: ftthZone,
      ftthFdt: ftthFdt,
      ftthFat: ftthFat,
      password: password,
      isEnabled: isEnabled,
      isOnlineFlag: isOnlineFlag,
      ipAddress: ipAddress,
      staticIp: staticIp,
      sessionTime: sessionTime,
      downloadBytes: downloadBytes,
      uploadBytes: uploadBytes,
      deviceVendor: deviceVendor,
      discount: discount,
      price: price,
      dailyTrafficTotal: dailyTrafficTotal,
      dailyUpload: dailyUpload,
      dailyDownload: dailyDownload,
      latitude: latitude,
      longitude: longitude,
      addressRaw: addressRaw,
      isFixedPrice: isFixedPrice,
      needsRepricing: needsRepricing,
      basePackagePrice: basePackagePrice,
      abandonedFlag: abandonedFlag,
      companyKey: companyKey,
      debtSince: debtSince,
      debtKind: debtKind,
    );
  }
}

/// Package catalogue entry from /api/v2/packages — name + sale price
/// for the subscriber. Used by `Subscriber.enrichWithPackages` to fill
/// in fields the with-phones row doesn't carry.
class PackageInfo {
  const PackageInfo({required this.name, this.price});
  final String name;
  final num? price;
}

/// حقل الوطني نصّاً مقصوصاً، أو null (فارغٌ/غائب).
String? _ftthStr(Object? v) {
  final t = v?.toString().trim();
  return t == null || t.isEmpty ? null : t;
}
