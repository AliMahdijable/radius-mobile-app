/// «واتساب واحد لكلّ صفحاتك» (١٨ ديسمبر ٢٠٢٦ — المالك: «الجلسة مال الواتساب … تتشير الى اكثر من صفحة … كلهن ينقرن من جلسة
/// واحدة» و«اهم شي تتاكد من مشاركه الواتساب من اكثر من صفحه انها تشتغل صحيح»). صفحةٌ ترسل من واتساب صفحةٍ أخرى من صفحات الحساب:
/// رسائلها تخرج من ذلك الرقم بقوالبها واسمها، والحدّ اليوميّ للأرقام الجديدة وإعدادات الإرسال واحدةٌ للرقم (تُضبط من صفحته).
///   GET    /api/account/wa-share             ⇒ [WaShareState] (صفحات الحساب مديراً، وحال واتسابها، ومشاركاتها)
///   PUT    /api/account/wa-share             { admin_id, host_admin_id }
///   DELETE /api/account/wa-share/:adminId
/// طبقة الحساب ([AccountApi]): توكن الحساب وحده، والخادم يتحقّق أنّ الصفحتين من صفحات هذا الحساب.
/// ١٩ ديسمبر (تجربة المالك): «الصفحة التابعة تتبع الرئيسيّة» — قوالب التابعة ورسائلها المجدولة وإعدادات واتسابها نسخةٌ من مضيفها
/// (الخادم يزامنها ويرفض تعديلها من التابعة)، وترجع كما كانت حين تعود مستقلّة. وكلّ صفحةٍ باسمها ([pageName]) ويوزر أدمنها ورابطها —
/// كانت صفحات الشركة الواحدة كلّها «رابطها» (label).
class WaSharePage {
  const WaSharePage({
    required this.adminId,
    this.label,
    this.pageName,
    this.sasCode,
    this.username,
    required this.enabled,
    required this.connected,
    this.phoneTail,
    this.sharesFrom,
    this.sharers = const [],
  });

  final String adminId;

  /// رابط ساسها (يتكرّر لصفحات الشركة الواحدة).
  final String? label;

  /// اسم الصفحة («اسم الوكيل») من الخادم — null بلا اسمٍ أو من خادمٍ أقدم.
  final String? pageName;
  final String? sasCode;
  final String? username;

  /// مفتاح المالك مفتوحٌ لهذه الصفحة.
  final bool enabled;
  final bool connected;

  /// آخر أرقام رقمها (أو null).
  final String? phoneTail;

  /// ترسل من واتساب هذه الصفحة (معرّفها) — null = واتسابها هي.
  final String? sharesFrom;

  /// صفحاتٌ ترسل من واتساب هذه الصفحة.
  final List<String> sharers;

  bool get isSharer => (sharesFrom ?? '').isNotEmpty;
  bool get isHost => sharers.isNotEmpty;

  /// اسمها كما يعرفه المدير: اسمها («اسم الوكيل»)، وإلّا يوزر أدمنها، وإلّا رابطها، وإلّا معرّفها.
  String get name {
    final n = pageName?.trim() ?? '';
    if (n.isNotEmpty) return n;
    final u = username?.trim() ?? '';
    if (u.isNotEmpty) return u;
    final l = label?.trim() ?? '';
    return l.isNotEmpty ? l : adminId;
  }

  /// سطر التعريف تحت الاسم: «يوزر الأدمن · الرابط» — بلا تكرار ما صار هو الاسم. فارغ ⇒ لا سطر.
  String get idLine {
    final n = name;
    final parts = <String>[];
    for (final x in [username?.trim() ?? '', label?.trim() ?? '']) {
      if (x.isNotEmpty && x != n && !parts.contains(x)) parts.add(x);
    }
    return parts.join(' · ');
  }

  static WaSharePage? fromJson(Object? d) {
    if (d is! Map) return null;
    final id = d['admin_id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final wa = d['wa'] is Map ? d['wa'] as Map : const {};
    final from = d['shares_from']?.toString();
    return WaSharePage(
      adminId: id,
      label: d['label']?.toString(),
      pageName: (d['name']?.toString().trim() ?? '').isEmpty ? null : d['name'].toString().trim(),
      sasCode: d['sas_code']?.toString(),
      username: d['username']?.toString(),
      enabled: d['enabled'] == true,
      connected: wa['connected'] == true,
      phoneTail: (wa['phone_tail']?.toString() ?? '').isEmpty ? null : wa['phone_tail'].toString(),
      sharesFrom: (from ?? '').isEmpty ? null : from,
      sharers: [for (final x in (d['sharers'] is List ? d['sharers'] as List : const [])) x.toString()],
    );
  }
}

class WaShareState {
  const WaShareState(this.pages);
  final List<WaSharePage> pages;

  WaSharePage? page(String? id) {
    for (final p in pages) {
      if (p.adminId == id) return p;
    }
    return null;
  }

  /// `{ok:true, pages:[…]}` ⇒ الحال؛ غيره ⇒ null.
  static WaShareState? fromJson(Object? d) {
    if (d is! Map || d['ok'] != true || d['pages'] is! List) return null;
    return WaShareState([
      for (final p in d['pages'] as List)
        if (WaSharePage.fromJson(p) != null) WaSharePage.fromJson(p)!,
    ]);
  }
}

typedef WaShareResult = ({WaShareState? data, String? error, String? code});

// عزلٌ ثنائيّ الاتّجاه (LRI … PDI): «…4568» يبقى كما هو داخل الجملة العربيّة (والأسماء بـiso() من core/util/bidi).
final String _lri = String.fromCharCode(0x2066);
final String _pdi = String.fromCharCode(0x2069);

/// «…4568» معزولاً، أو فارغ.
String waPhoneTail(String? t) => (t ?? '').isEmpty ? '' : '$_lri…$t$_pdi';
