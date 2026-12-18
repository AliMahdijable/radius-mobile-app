/// «كل الشركات»: شركةٌ من شركات حساب Pro (صفّ `GET /api/account/merged/companies`) — كقارئ الويب (client-v2 lib/merged.ts
/// parseMergedCompanies) حرفاً: مفتاحٌ بصيغته وإلّا يُسقط، والمكرّر يُسقط، والعملة مجهولةٌ (null) لساسٍ لم تُقرأ عملته.
/// kit = «الشركات المُضافة» (providerKit بالخادم — نبض، AccessGate…؛ «كل الشركات» لها منذ ba3a054، ٣٠ أكتوبر).
enum MergedProvider { sas4, earthlink, ftth, fiberx, kit }

enum MergedStatus { ok, needsLogin, unavailable, loading }

class MergedCompany {
  const MergedCompany({
    required this.key,
    required this.code,
    required this.username,
    required this.name,
    required this.provider,
    required this.colorIndex,
    required this.adminId,
    required this.ns,
    required this.currency,
    required this.home,
    required this.status,
    required this.index,
    this.reason,
    this.message,
    this.retryAfterMs,
    this.employeeId,
    this.current = false,
    this.primary = false,
    this.writes,
    this.permissions,
    this.fxMoney,
  });

  /// c + 12 hex — هو x-company-key.
  final String key;

  /// كود الساس (supernet، jt، earthlink…).
  final String code;

  /// يوزر المدير في الربط — يحسم تحت أيّ صفحةٍ يُعرض مشتركٌ تراه صفحتان (المدير المباشر).
  final String username;

  /// الاسم للعرض (صفحتان بالاسم نفسه ⇒ «الاسم · اليوزر» من الخادم).
  final String name;
  final MergedProvider provider;

  /// ترتيب الشركة في الحساب — مرجع لونها.
  final int colorIndex;

  /// المعرّف المؤهَّل (jt:6836، earthlink:12، العاري لسوبرنت).
  final String adminId;

  /// مجال إزالة المكرّر: SAS4 = مضيف الساس (صفحتان على ساسٍ واحد تشتركان)، EL/FTTH = الموزّع.
  final String ns;

  /// العملة — المجاميع تجمع IQD وحدها؛ null: لم يعرفها الخادم ⇒ تُسمّى ولا تُجمع.
  final String? currency;

  /// الساس الأصل (سوبرنت).
  final bool home;
  final MergedStatus status;

  /// سبب الحال غير ok (session، captcha، 2fa، subscription-ended، ftth_web_only…).
  final String? reason;

  /// نصّ الخادم العربيّ للحال غير ok.
  final String? message;
  final int? retryAfterMs;

  /// ترتيبها في الردّ (ترتيب الربط) — «الأقدم ربطاً» في إزالة المكرّر.
  final int index;

  // ── «كل الصفحات» للموظّف (٩ نوفمبر — GET /api/v2/employee-merged/companies): حقولٌ يرسلها ردّ الموظّف وحده (المالك بلاها) ──

  /// صفّ الموظّف في هذه الصفحة (التنقّل إليها من «صفحاتي» به).
  final int? employeeId;

  /// صفحة توكنه الآن (الجلسة المفتوحة) — هي «المفتوحة» في الوضع، وكتابتها وحدها تُنفَّذ من هنا (المرحلة الأولى).
  final bool current;

  /// صفحته الأصليّة (التي يدخل بها).
  final bool primary;

  /// الخادم يقبل الكتابة عليها من «كل الصفحات» — null: لم يقلها (المالك، أو خادمٌ أقدم).
  final bool? writes;

  /// خريطة صلاحيّاته في هذه الصفحة (الافتراضيّة + المحفوظة لصفّه فيها — مفاتيح `/api/v2/employees/me` نفسها). null: المالك، أو
  /// خادمٌ أقدم بلاها ⇒ يبقى ما كان (صلاحيّات صفحته الحاليّة، والخادم يحكم الباقي).
  final Map<String, bool>? permissions;

  /// فايبر اكس — المرحلة الثانية (١٨ ديسمبر — المالك: «فايبر اكس اكملها»): الخادم يفتح التسديد وإضافة الدين والتفعيل لمشترك هذه
  /// الشركة من «كل الشركات» (`fx_money` — مفتاح fxw_routed لمعرّف صفحتها). null: ليست فايبر اكس أو خادمٌ أقدم ⇒ مقفلةٌ كما كانت
  /// ([MergedMode.writeLockFor] بـ`money`).
  final bool? fxMoney;

  static Map<String, bool>? _perms(Object? v) {
    if (v is! Map) return null;
    return Map<String, bool>.unmodifiable({
      for (final e in v.entries) '${e.key}': e.value == true || e.value == 1 || e.value == '1',
    });
  }

  /// FTTH يعمل من الويب وحده الآن (الخادم يرفضه من التطبيق: ftth_web_only).
  // فايبر اكس (١٧ ديسمبر — المالك: «اي هم يطلعون»): الخادم يعدّها في «كل الشركات» خلف fx_routed ويوجّه قراءاتها وحدها ⇒ تدخل الدمج
  // للقراءة، وكتاباتها مقفلةٌ بسببها ([MergedMode.writeLockFor]). مفتاحٌ مطفأ أو خادمٌ أقدم ⇒ لا يعدّها أصلاً فلا تظهر.
  // الشركة المُضافة (kit) تمرّ بعقود SAS4 نفسها، والتطبيق خلف مفتاحها بالخادم (`<name>_app`): مغلقٌ ⇒ حالها unavailable
  // بسببها (kit_web_only) فلا تدخل الدمج — لا قرار هنا.
  bool get appCapable => provider != MergedProvider.ftth;

  /// تُسأل وتدخل الدمج والمجاميع.
  bool get usable => status == MergedStatus.ok && appCapable;

  static final RegExp _keyRe = RegExp(r'^c[0-9a-f]{12}$');

  static String? _text(Object? v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static int? _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}'.trim());
  }

  static MergedProvider _provider(Object? v) => switch ('${v ?? ''}'.toLowerCase()) {
        'earthlink' => MergedProvider.earthlink,
        'ftth' => MergedProvider.ftth,
        'fiberx' => MergedProvider.fiberx,
        'kit' => MergedProvider.kit,
        _ => MergedProvider.sas4,
      };

  static MergedStatus _status(Object? v) => switch (v) {
        'ok' => MergedStatus.ok,
        'needs_login' => MergedStatus.needsLogin,
        'loading' => MergedStatus.loading,
        _ => MergedStatus.unavailable,
      };

  /// صفوف الردّ ⇒ الشركات (مفتاحٌ بلا صيغته أو مكرّرٌ يُسقط).
  static List<MergedCompany> listFrom(Object? raw) {
    final list = raw is List ? raw : const [];
    final out = <MergedCompany>[];
    final seen = <String>{};
    for (final row in list) {
      if (row is! Map) continue;
      final key = _text(row['key']);
      if (key == null || !_keyRe.hasMatch(key) || !seen.add(key)) continue;
      final code = (_text(row['code']) ?? '').toLowerCase();
      final provider = _provider(row['provider']);
      final ci = _int(row['color_index']);
      final cur = _text(row['currency']);
      out.add(MergedCompany(
        key: key,
        code: code,
        username: _text(row['username']) ?? '',
        name: _text(row['name']) ?? (code.isEmpty ? key : code),
        provider: provider,
        colorIndex: ci != null && ci >= 0 ? ci : out.length,
        adminId: _text(row['admin_id']) ?? '',
        ns: _text(row['ns']) ?? key,
        currency: cur != null ? cur.toUpperCase() : (provider != MergedProvider.sas4 ? 'IQD' : null),
        home: row['home'] == true || row['home'] == 1,
        status: _status(row['status']),
        reason: _text(row['reason']),
        message: _text(row['message']),
        retryAfterMs: _int(row['retry_after_ms']),
        index: out.length,
        employeeId: _int(row['employee_id']),
        current: row['current'] == true,
        primary: row['primary'] == true,
        writes: row['writes'] is bool ? row['writes'] as bool : null,
        permissions: _perms(row['permissions']),
        fxMoney: row['fx_money'] is bool ? row['fx_money'] as bool : null,
      ));
    }
    return out;
  }
}

/// ردّ الشركات: التوجيه والتنفيذ مفتوحان لهذا الحساب؟ وشركاته.
class MergedCompaniesData {
  const MergedCompaniesData({required this.routing, required this.writes, required this.companies});

  final bool routing;
  final bool writes;
  final List<MergedCompany> companies;

  static MergedCompaniesData from(Map<String, dynamic>? d) {
    if (d == null) return const MergedCompaniesData(routing: false, writes: false, companies: []);
    final routing = d['routing'] == true;
    return MergedCompaniesData(
      routing: routing,
      writes: routing && d['writes'] == true,
      companies: MergedCompany.listFrom(d['companies']),
    );
  }

  List<MergedCompany> get usable => companies.where((c) => c.usable).toList();
}
