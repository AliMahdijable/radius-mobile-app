import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/arabic_text.dart' show latinDigits;
import '../core/util/format.dart';
import '../widgets/delivery_channels.dart';
import 'api_client.dart';

/// «إيقاف المدينين» (٢٨ نوفمبر — المالك: «يطفى بعد كذا مدة… كل هاي لازم يصير بشكل عمليات اختيارية» ⇒ «تمام» على «يسألك أوّل»؛
/// ٢٩ نوفمبر: «واضف تحديد ايام معينه هم»، ثمّ «كمل التطبيق»).
///
/// أنواع ردّ الخادم (server/debtCutoffRoutes.js — `/api/v2/debt-cutoff/*`) ومساعدات العرض، مطابقةٌ للموقع
/// (client-v2 `src/lib/debt-cutoff.ts`). الحساب كلّه بالخادم: الديون الباقية بتاريخها ونوعها، ومهلة كلّ نوع، والجديد بعد التشغيل
/// وحده، ومن يُطفأ ويرجع — هنا قراءةٌ وأزرار. القائمة صفحاتٌ ([DebtCutoffApi.pageSize])، والعدّادات ومجموع المستحقّ من الخادم للكلّ.

enum DcCat { activation, sale, manual, old }

enum DcStatus { due, disabled, warn, watch, mismatch }

DcCat? dcCatOf(Object? v) {
  for (final c in DcCat.values) {
    if (c.name == v) return c;
  }
  return null;
}

DcStatus? dcStatusOf(Object? v) {
  for (final s in DcStatus.values) {
    if (s.name == v) return s;
  }
  return null;
}

const Map<DcCat, String> dcCatLabel = {
  DcCat.activation: 'دين تفعيل',
  DcCat.sale: 'دين بيع مواد',
  DcCat.manual: 'دين يدويّ',
  DcCat.old: 'دين قديم',
};

const Map<DcStatus, String> dcStatusLabel = {
  DcStatus.due: 'مستحقّ إيقاف',
  DcStatus.disabled: 'موقوف بسبب الدين',
  DcStatus.warn: 'تنتهي مهلته خلال يوم',
  DcStatus.watch: 'ضمن المهلة',
  DcStatus.mismatch: 'راجع حسابه',
};

/// خيارات المهلة: «لا · 3 أيّام · أسبوع · أسبوعين · شهر» (كلمات المقترح المعتمد)، وخانة «أيّامٍ معيّنة» ١–[dcMaxDays].
const List<int?> dcDayChoices = [null, 3, 7, 14, 30];

/// أقصى مهلةٍ يقبلها الخادم (server/debtCutoffCore.js `MAX_DAYS`).
const int dcMaxDays = 90;

bool dcIsPreset(int? v) => dcDayChoices.contains(v);

String dcDaysLabel(int? d) {
  if (d == null) return 'لا';
  return switch (d) {
    1 => 'يوم',
    2 => 'يومين',
    7 => 'أسبوع',
    14 => 'أسبوعين',
    30 => 'شهر',
    _ => d <= 10 ? '$d أيّام' : '$d يوماً',
  };
}

/// نصّ خانة «حدّد عدد الأيّام» كما يُعرض: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، ثلاث خاناتٍ على الأكثر.
String dcDaysInputText(String raw) {
  final t = latinDigits(raw).replaceAll(RegExp(r'\D'), '');
  return t.length > 3 ? t.substring(0, 3) : t;
}

/// «أيّامٌ معيّنة» يكتبها الوكيل ⇒ عددٌ صحيح بين ١ و[dcMaxDays]، أو null (فارغ/صفر/أكثر).
int? dcParseDays(String raw) {
  final t = dcDaysInputText(raw);
  if (t.isEmpty) return null;
  final n = int.tryParse(t);
  return n != null && n >= 1 && n <= dcMaxDays ? n : null;
}

int? _ms(Object? v) {
  if (v == null) return null;
  return DateTime.tryParse(v.toString())?.millisecondsSinceEpoch;
}

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

int _int(Object? v) => _num(v).round();

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

class DcSettings {
  const DcSettings({
    required this.enabled,
    required this.mode,
    required this.kinds,
    required this.reenable,
    required this.warn,
    required this.scope,
    this.channels = const DeliveryChoice.auto(),
    this.appliesFromMs,
  });

  /// مطفأة بإعدادات الوكيل ⇒ الخادم لا يرسل إلّا من أوقفناه (يرجعون حين يسدّدون أو بيده).
  final bool enabled;

  /// `ask` («يسألك أوّل» — الافتراض) أو `auto` («يطفي تلقائيّاً»).
  final String mode;

  /// مهلة كلّ نوعٍ بالأيّام — null = لا يدخل.
  final Map<DcCat, int?> kinds;

  /// `full` (دينه كلّه) أو `partial` (حتى الجزئيّ).
  final String reenable;
  final bool warn;

  /// قناة رسالة التحذير (٢٩ نوفمبر — المالك: «اذا ماكو واتساب تمر تلي واذا ماكو تلي تمر عبر التطبيق؟ او يكدر الوكيل يحدد القناه»):
  /// «تلقائي» (واتساب ثمّ تلغرام ثمّ التطبيق) أو ما يختاره الوكيل. خادمٌ بلاها ⇒ «تلقائي».
  final DeliveryChoice channels;

  /// `new` (الجديدة من التشغيل) أو `all` (كلّ الديون، ومعها «القديم»).
  final String scope;

  /// منذ متى شُغّلت — الديون قبلها لا تدخل إلّا بـ«كلّ الديون».
  final int? appliesFromMs;

  bool get auto => mode == 'auto';

  static int? _day(Object? x) {
    final n = x is num ? x.toInt() : int.tryParse('${x ?? ''}');
    return n != null && n >= 1 && n <= dcMaxDays ? n : null;
  }

  static DcSettings fromJson(Object? v) {
    final m = v is Map ? v : const {};
    final k = m['kinds'] is Map ? m['kinds'] as Map : const {};
    return DcSettings(
      enabled: m['enabled'] == true,
      mode: m['mode'] == 'auto' ? 'auto' : 'ask',
      kinds: {for (final c in DcCat.values) c: _day(k[c.name])},
      reenable: m['reenable'] == 'partial' ? 'partial' : 'full',
      warn: m['warn'] != false,
      scope: m['scope'] == 'all' ? 'all' : 'new',
      channels: DeliveryChoice.fromJson(m['channels']),
      appliesFromMs: _ms(m['applies_from']),
    );
  }

  DcSettings copyWith({String? mode, Map<DcCat, int?>? kinds, String? reenable, bool? warn, String? scope, DeliveryChoice? channels}) =>
      DcSettings(
        enabled: enabled,
        mode: mode ?? this.mode,
        kinds: kinds ?? this.kinds,
        reenable: reenable ?? this.reenable,
        warn: warn ?? this.warn,
        scope: scope ?? this.scope,
        channels: channels ?? this.channels,
        appliesFromMs: appliesFromMs,
      );

  DcSettings withKind(DcCat c, int? days) => copyWith(kinds: {...kinds, c: days});

  /// جسم المعاينة كالموقع: التشغيل وكلّ ما بالمسودّة إلّا القناة (لا تغيّر العدّ).
  Map<String, dynamic> toPreviewBody() => {
        'enabled': true,
        'mode': mode,
        'kinds': {for (final c in DcCat.values) c.name: kinds[c]},
        'reenable': reenable,
        'warn': warn,
        'scope': scope,
      };

  /// جسم الحفظ: المعاينة ومعها قناة التحذير ('auto' أو قائمة).
  Map<String, dynamic> toBody() => {...toPreviewBody(), 'channels': channels.toJson()};
}

class DcCounts {
  const DcCounts({
    required this.indebt,
    required this.watch,
    required this.warn,
    required this.due,
    required this.disabled,
    required this.exempt,
    required this.mismatch,
    required this.dueSum,
  });
  final int indebt;
  final int watch;
  final int warn;
  final int due;
  final int disabled;
  final int exempt;
  final int mismatch;

  /// مجموع الباقي المستحقّ لكلّ «مستحقّ إيقاف» — من الخادم للكلّ (لا من الصفحة المحمَّلة).
  final num dueSum;

  /// «الكلّ» في المرشّحات: كلّ من بالقائمة (المستثنى لا يُدرج ما لم يكن موقوفاً).
  int get listed => due + disabled + warn + watch + mismatch;

  int of(DcStatus? s) => switch (s) {
        DcStatus.due => due,
        DcStatus.disabled => disabled,
        DcStatus.warn => warn,
        DcStatus.watch => watch,
        DcStatus.mismatch => mismatch,
        null => listed,
      };

  static DcCounts fromJson(Object? v) {
    final m = v is Map ? v : const {};
    return DcCounts(
      indebt: _int(m['indebt']),
      watch: _int(m['watch']),
      warn: _int(m['warn']),
      due: _int(m['due']),
      disabled: _int(m['disabled']),
      exempt: _int(m['exempt']),
      mismatch: _int(m['mismatch']),
      dueSum: _num(m['due_sum']),
    );
  }
}

class DcDebt {
  const DcDebt({this.id, required this.cat, required this.atMs, required this.amount, required this.left, required this.deadlineMs});
  final int? id;
  final DcCat cat;
  final int atMs;
  final num amount;

  /// الباقي منه بعد التسديدات (FIFO بالخادم).
  final num left;
  final int deadlineMs;

  static DcDebt? fromJson(Object? v) {
    if (v is! Map) return null;
    final cat = dcCatOf(v['cat']);
    final at = _ms(v['at']);
    final dl = _ms(v['deadline']);
    if (cat == null || at == null || dl == null) return null;
    final id = v['id'];
    return DcDebt(id: id is num ? id.toInt() : int.tryParse('${id ?? ''}'), cat: cat, atMs: at, amount: _num(v['amount']), left: _num(v['left']), deadlineMs: dl);
  }
}

class DcItem {
  const DcItem({
    required this.sub,
    this.username,
    this.name,
    this.idx,
    required this.status,
    required this.dueTotal,
    required this.balance,
    required this.due,
    this.nextAtMs,
    required this.exempt,
    this.postponedUntilMs,
    this.disabledAtMs,
    this.disabledBy,
    this.lastError,
    this.ruleId,
    this.ruleName,
  });

  /// مفتاحه عند الخادم (اليوزر لايرث لنك والمضافة، ورقمه للساس).
  final String sub;
  final String? username;

  /// اسمه العربيّ حين يُعرف (العربيّ ثمّ اليوزر كالتقارير) — null إذا تعذّر الدليل.
  final String? name;
  final String? idx;
  final DcStatus status;
  final num dueTotal;
  final num balance;
  final List<DcDebt> due;
  final int? nextAtMs;
  final bool exempt;
  final int? postponedUntilMs;
  final int? disabledAtMs;

  /// من أوقفه (يوزر المنفّذ) أو `auto`.
  final String? disabledBy;
  final String? lastError;

  /// «جدولة الإيقاف» (٥ ديسمبر): مستحقٌّ/موقوفٌ بقاعدةٍ مجدولة — رقمها واسمها (الاسم قد يكون فارغاً).
  final int? ruleId;
  final String? ruleName;

  static DcItem? fromJson(Object? v) {
    if (v is! Map) return null;
    final sub = _str(v['sub']);
    final st = dcStatusOf(v['status']);
    if (sub == null || st == null) return null;
    return DcItem(
      sub: sub,
      username: _str(v['username']),
      name: _str(v['name']),
      idx: _str(v['idx']),
      status: st,
      dueTotal: _num(v['due_total']),
      balance: _num(v['balance']),
      due: [for (final x in (v['due'] is List ? v['due'] as List : const [])) DcDebt.fromJson(x)].whereType<DcDebt>().toList(),
      nextAtMs: _ms(v['next_at']),
      exempt: v['exempt'] == true,
      postponedUntilMs: _ms(v['postponed_until']),
      disabledAtMs: _ms(v['disabled_at']),
      disabledBy: _str(v['disabled_by']),
      lastError: _str(v['last_error']),
      ruleId: v['rule'] is Map ? int.tryParse('${(v['rule'] as Map)['id'] ?? ''}') : null,
      ruleName: v['rule'] is Map ? _str((v['rule'] as Map)['name']) : null,
    );
  }
}

class DcList {
  const DcList({required this.settings, required this.counts, required this.items, required this.total, required this.offset, required this.hasMore});
  final DcSettings settings;
  final DcCounts counts;
  final List<DcItem> items;

  /// عدد من بالقائمة بالمرشّح المطلوب (لا الصفحة).
  final int total;
  final int offset;
  final bool hasMore;

  static DcList? fromJson(Object? v) {
    if (v is! Map || v['settings'] is! Map || v['counts'] is! Map || v['items'] is! List) return null;
    return DcList(
      settings: DcSettings.fromJson(v['settings']),
      counts: DcCounts.fromJson(v['counts']),
      items: [for (final x in v['items'] as List) DcItem.fromJson(x)].whereType<DcItem>().toList(),
      total: _int(v['total']),
      offset: _int(v['offset']),
      hasMore: v['has_more'] == true,
    );
  }
}

class DcMe {
  const DcMe({required this.featureEnabled, required this.canManage, required this.canToggle});
  final bool featureEnabled;

  /// الإعدادات: المدير، أو الموظّف بمفتاح «تعديل الإعدادات».
  final bool canManage;

  /// الإيقاف والتشغيل والتأجيل والاستثناء: المدير، أو الموظّف بمفتاح «إيقاف الحساب».
  final bool canToggle;

  static DcMe? fromJson(Object? v) {
    if (v is! Map) return null;
    return DcMe(featureEnabled: v['feature_enabled'] == true, canManage: v['can_manage'] == true, canToggle: v['can_toggle'] == true);
  }
}

// ─────────────────────────── نصوصٌ (نقيّة، مطابقةٌ للموقع) ───────────────────────────

String dcIqd(num v) => '$kCurrencyCode ${formatIQD(v)}';

/// «2026/11/22» بتوقيت بغداد.
String dcDay(int? ms) {
  if (ms == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}/${two(d.month)}/${two(d.day)}';
}

/// سطر دينٍ مستحقّ: «دين تفعيل 35,000 د.ع · من 2026/11/20 · انتهت مهلته 2026/11/27».
String dcDebtLine(DcDebt x) => '${dcCatLabel[x.cat]} ${dcIqd(x.left)} · من ${dcDay(x.atMs)} · انتهت مهلته ${dcDay(x.deadlineMs)}';

/// ملخّص الإعدادات بسطر: «تفعيل: أسبوع · بيع مواد: 3 أيّام · يسألك أوّل».
String dcSettingsLine(DcSettings s) {
  final parts = <String>[
    for (final c in const [DcCat.activation, DcCat.sale, DcCat.manual])
      if (s.kinds[c] != null) '${dcCatLabel[c]!.replaceFirst('دين ', '')}: ${dcDaysLabel(s.kinds[c])}',
  ];
  if (s.scope == 'all' && s.kinds[DcCat.old] != null) parts.add('القديم: ${dcDaysLabel(s.kinds[DcCat.old])}');
  parts.add(s.auto ? 'يطفي تلقائيّاً' : 'يسألك أوّل');
  return parts.join(' · ');
}

/// العنوان والسطر الثاني: الاسم العربيّ أوّلاً واليوزر بعده (المالك: «العربي ومن ثم اليوزر»)؛ بلا اسمٍ ⇒ اليوزر عنوانٌ وحده.
({String title, String? user}) dcWho(DcItem it) {
  final user = (it.username ?? it.sub).trim();
  final name = (it.name ?? '').trim();
  return name.isNotEmpty && name.toLowerCase() != user.toLowerCase() ? (title: name, user: user) : (title: user, user: null);
}

// ─────────────────────────── الخادم ───────────────────────────

/// نتيجة نداء: البيانات، أو نصّ الرفض العربيّ (و`code` الخادم إن وُجد).
class DcResult<T> {
  const DcResult({this.data, this.message, this.code});
  final T? data;
  final String? message;
  final String? code;
  bool get ok => data != null;
}

/// نتيجة كلّ مشتركٍ في الإيقاف/التشغيل: `skipped` = لم يُنادَ (`clear` سدّد، `watch`، `mismatch`، `busy`، `not_ours`).
class DcActOne {
  const DcActOne({required this.sub, required this.ok, this.skipped, this.message, this.untilMs});
  final String sub;
  final bool ok;
  final String? skipped;
  final String? message;

  /// التشغيل وما زال عليه مستحقّ ⇒ مهلته الجديدة (بطول مهلة دينه نفسها).
  final int? untilMs;
}

class DcActResult {
  const DcActResult({required this.results, required this.done});
  final List<DcActOne> results;

  /// كم أُطفئ/شُغّل فعلاً.
  final int done;

  List<DcActOne> get failed => [for (final r in results) if (!r.ok && r.skipped == null) r];

  static DcActResult fromJson(Object? v, String countKey) {
    final m = v is Map ? v : const {};
    final rs = <DcActOne>[
      for (final x in (m['results'] is List ? m['results'] as List : const []))
        if (x is Map && _str(x['sub']) != null)
          DcActOne(sub: _str(x['sub'])!, ok: x['ok'] == true, skipped: _str(x['skipped']), message: _str(x['message']), untilMs: _ms(x['until'])),
    ];
    return DcActResult(results: rs, done: _int(m[countKey]));
  }
}

/// آخر جواب «هل فُتحت «إيقاف المدينين» لصفحة الجلسة؟» — ليظهر كرتها في «التقارير» من أوّل إطار حين تُفتح ثانيةً، والخادم
/// يُسأل مع كلّ فتح. يُمسح مع الجلسة ([SessionManager]) فلا يُعرض لصفحةٍ أخرى، وجوابٌ وصل بعد تبدّل الجلسة يُهمل.
class DebtCutoffState {
  DebtCutoffState._();

  static DcMe? last;
  static int _epoch = 0;

  static void reset() {
    _epoch++;
    last = null;
  }

  /// يسأل الخادم ويحفظ جوابه؛ تعذُّر السؤال يُبقي المعروف (لا يختفي الكرت بعثرة شبكة).
  static Future<DcMe?> refresh() async {
    final epoch = _epoch;
    final me = await DebtCutoffApi.me();
    if (epoch != _epoch) return last;
    if (me != null) last = me;
    return last;
  }
}

class DebtCutoffApi {
  DebtCutoffApi._();

  static const _base = '/api/v2/debt-cutoff';

  /// صفحة القائمة من الخادم (الموقع بالرقم نفسه).
  static const pageSize = 50;

  /// أقصى ما يقبله الإيقاف/الجلب بطلبٍ واحد (server/debtCutoff.js `LIST_LIMIT_MAX`).
  static const maxBatch = 200;

  static DcResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final body = e.response?.data;
      if (body is Map) return DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());
      return DcResult<T>(message: fallback);
    }
    if (!kReleaseMode) debugPrint('🔴 debt-cutoff: $e');
    return DcResult<T>(message: fallback);
  }

  static DcResult<T> _refused<T>(Map body, String fallback) =>
      DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());

  /// هل الميزة مفتوحةٌ لهذه الصفحة، وماذا أملك فيها؟ null = تعذّر السؤال (يُعامل مطفأً — لا كرت ولا أخطاء).
  static Future<DcMe?> me() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/me');
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      return DcMe.fromJson(body['data']);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 debt-cutoff me: $e');
      return null;
    }
  }

  /// صفحةٌ من القائمة بمرشّحها ([status] null = الكلّ)، بعد أوّل [offset].
  static Future<DcResult<DcList>> list({DcStatus? status, int offset = 0, int limit = pageSize}) async {
    const fb = 'تعذّر جلب القائمة';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '$_base/list',
        queryParameters: {'status': status?.name ?? 'all', 'offset': offset, 'limit': limit},
      );
      final body = r.data ?? const {};
      final l = DcList.fromJson(body['data']);
      if (body['success'] != true || l == null) return _refused(body, fb);
      return DcResult(data: l);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// كلّ المستحقّين (لـ«إيقاف الكلّ») — صفحاتٌ من [maxBatch] حتى [cap].
  static Future<DcResult<List<DcItem>>> allDue({int cap = 1000}) async {
    final out = <DcItem>[];
    var offset = 0;
    while (out.length < cap) {
      final r = await list(status: DcStatus.due, offset: offset, limit: maxBatch);
      if (!r.ok) return DcResult(message: r.message, code: r.code);
      out.addAll(r.data!.items);
      if (!r.data!.hasMore || r.data!.items.isEmpty) break;
      offset += r.data!.items.length;
    }
    return DcResult(data: out);
  }

  static Future<DcResult<DcSettings>> saveSettings(Map<String, dynamic> body) async {
    const fb = 'تعذّر الحفظ';
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$_base/settings', data: body);
      final b = r.data ?? const {};
      if (b['success'] != true || b['data'] is! Map) return _refused(b, fb);
      return DcResult(data: DcSettings.fromJson(b['data']));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// معاينة إعداداتٍ قبل حفظها: كم يدخل وكم يستحقّ لو شُغّلت بها.
  static Future<DcResult<DcCounts>> preview(Map<String, dynamic> body) async {
    const fb = 'تعذّرت المعاينة';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/preview', data: body);
      final b = r.data ?? const {};
      final d = b['data'];
      if (b['success'] != true || d is! Map || d['counts'] is! Map) return _refused(b, fb);
      return DcResult(data: DcCounts.fromJson(d['counts']));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<DcActResult>> _act(String path, Map<String, dynamic> body, String countKey, String fb) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/$path', data: body);
      final b = r.data ?? const {};
      if (b['success'] != true) return _refused(b, fb);
      return DcResult(data: DcActResult.fromJson(b['data'], countKey));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// الإيقاف: الخادم يعيد الحساب لحظتها ولا يطفي إلّا المستحقّ فعلاً.
  static Future<DcResult<DcActResult>> disable(List<String> subs) =>
      _act('disable', {'subs': subs}, 'disabled', 'تعذّر الإيقاف — أعد المحاولة');

  /// التشغيل لمن أوقفناه (أو حاولنا ولم يتأكّد).
  static Future<DcResult<DcActResult>> enable(List<String> subs) =>
      _act('enable', {'subs': subs}, 'enabled', 'تعذّر التشغيل — أعد المحاولة');

  /// التأجيل [days] (١–٣٠) ⇒ حتى متى.
  static Future<DcResult<int?>> postpone(List<String> subs, int days) async {
    const fb = 'تعذّر التأجيل';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/postpone', data: {'subs': subs, 'days': days});
      final b = r.data ?? const {};
      if (b['success'] != true) return _refused(b, fb);
      final d = b['data'];
      return DcResult(data: d is Map ? _ms(d['until']) ?? 0 : 0);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// «لا يطفى أبداً» ([on]) أو رجوعه ضمن الإيقاف.
  static Future<DcResult<bool>> exempt(String sub, bool on) async {
    const fb = 'تعذّر الحفظ';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/exempt', data: {'sub': sub, 'on': on});
      final b = r.data ?? const {};
      if (b['success'] != true) return _refused(b, fb);
      final d = b['data'];
      return DcResult(data: d is Map ? d['exempt'] == true : on);
    } catch (e) {
      return _fail(e, fb);
    }
  }
}
