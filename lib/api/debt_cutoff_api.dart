import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/arabic_text.dart' show latinDigits;
import '../core/util/format.dart';
import '../widgets/delivery_channels.dart';
import '../services/auth_storage.dart';
import 'api_client.dart';
import 'company_route.dart';
import 'subscribers_api.dart';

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
  // أوضح (١٠ ديسمبر — المالك: «شرحها مو واضح»؛ وفصحى: «لاتستخدم اللغة الجلفيه بالبرنامج»): كانت «مستحقّ إيقاف» · «راجع حسابه»
  DcStatus.due: 'انتهت مهلته',
  DcStatus.disabled: 'موقوف بسبب الدين',
  DcStatus.warn: 'تنتهي مهلته خلال يوم',
  DcStatus.watch: 'ضمن المهلة',
  DcStatus.mismatch: 'حسابه يحتاج مراجعة',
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

/// «أيّامٌ بلا إطفاء» (٩ ديسمبر — الإعدادات المتقدّمة): أيّام الأسبوع ببغداد (0=الأحد…6=السبت)، وتواريخ بعينها ('YYYY-MM-DD')،
/// و«إيقاف مؤقّت حتى» — لا إيقاف تلقائيّ ولا تشغيل قاعدةٍ فيها (رسائل التحذير تبقى، والإيقاف باليد متاح).
class DcQuiet {
  const DcQuiet({this.days = const [], this.dates = const [], this.untilMs, this.untilDay});
  final List<int> days;
  final List<String> dates;

  /// «حتى» كما حفظه الخادم (نهاية يومه = ٠٠:٠٠ التالي ببغداد).
  final int? untilMs;

  /// «حتى» كما اختاره الوكيل الآن ('YYYY-MM-DD' — الخادم يجعله نهاية يومه)؛ يغلب [untilMs] بالحفظ.
  final String? untilDay;

  bool get isEmpty => days.isEmpty && dates.isEmpty && untilMs == null && untilDay == null;

  /// يوم «حتى» للعرض وللخانة: المختار، وإلّا يوم المحفوظ (نهاية اليوم تُعرض يومَها لا الغد).
  String? get untilYmd => untilDay ?? (untilMs == null ? null : dcYmd(untilMs! - 1));

  static final _ymd = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static DcQuiet fromJson(Object? v) {
    final m = v is Map ? v : const {};
    final days = <int>{
      for (final x in (m['days'] is List ? m['days'] as List : const []))
        if ((x is num ? x.toInt() : int.tryParse('$x')) case final int n when n >= 0 && n <= 6) n,
    }.toList()
      ..sort();
    final dates = <String>{
      for (final x in (m['dates'] is List ? m['dates'] as List : const []))
        if (_ymd.hasMatch('$x')) '$x',
    }.toList()
      ..sort();
    return DcQuiet(days: days, dates: dates, untilMs: _ms(m['until']));
  }

  DcQuiet copyWith({List<int>? days, List<String>? dates, String? untilDay, bool clearUntil = false}) => DcQuiet(
        days: days ?? this.days,
        dates: dates ?? this.dates,
        untilMs: clearUntil || untilDay != null ? null : untilMs,
        untilDay: clearUntil ? null : (untilDay ?? this.untilDay),
      );

  /// جسم الحفظ: «حتى» يوماً ('YYYY-MM-DD') أو null.
  Map<String, dynamic> toJson() => {'days': days, 'dates': dates, 'until': untilYmd};
}

/// أقصى «حدٍّ أدنى للدين» يقبله الخادم، وأقصى عدد تواريخ «بلا إطفاء».
const int dcMinAmountMax = 100000000;
const int dcQuietDatesMax = 60;

/// أسماء الأيّام برقم الخادم (0=الأحد) — للسطر؛ أزرار الأيّام بترتيب العراق (السبت أوّلاً) من `dcWeekdays` (debt_cutoff_rules_api).
const List<String> _dcDayNames = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];

/// «YYYY-MM-DD» بتوقيت بغداد.
String dcYmd(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// خانة «الحدّ الأدنى»: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، تسع خاناتٍ على الأكثر.
String dcMinAmountInputText(String raw) {
  final t = latinDigits(raw).replaceAll(RegExp(r'\D'), '');
  return t.length > 9 ? t.substring(0, 9) : t;
}

/// الحدّ من الخانة: فارغ ⇒ (value: null, bad: false) بلا حدّ؛ فوق [dcMinAmountMax] ⇒ bad.
({int? value, bool bad}) dcParseMinAmount(String raw) {
  final t = dcMinAmountInputText(raw);
  if (t.isEmpty) return (value: null, bad: false);
  final n = int.tryParse(t);
  return n == null || n > dcMinAmountMax ? (value: null, bad: true) : (value: n, bad: false);
}

/// «استثناء بالباقة» (٩ ديسمبر، البند ٢): باقةٌ لا يُطفأ مشتركوها — برقمها حين يُعرف، وإلّا باسمها.
class DcSkipPackage {
  const DcSkipPackage({this.id, required this.name});
  final String? id;
  final String name;

  static DcSkipPackage? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = _str(v['id']);
    final name = _str(v['name']) ?? '';
    if (id == null && name.isEmpty) return null;
    return DcSkipPackage(id: id, name: name);
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  @override
  bool operator ==(Object other) => other is DcSkipPackage && other.id == id && other.name == name;
  @override
  int get hashCode => Object.hash(id, name);
}

/// «استثناء بالمدير الفرعيّ» (البند ٣): `off` · `except` (استثنِ مشتركي هؤلاء) · `only` (الإيقاف لمشتركيهم وحدهم) — مديره المباشر.
class DcManagersRule {
  const DcManagersRule({this.mode = 'off', this.list = const []});
  final String mode;
  final List<String> list;

  bool get off => mode == 'off';

  static DcManagersRule fromJson(Object? v) {
    final m = v is Map ? v : const {};
    final list = [for (final x in (m['list'] is List ? m['list'] as List : const [])) if (_str(x) != null) _str(x)!];
    final mode = (m['mode'] == 'except' || m['mode'] == 'only') && list.isNotEmpty ? m['mode'] as String : 'off';
    return DcManagersRule(mode: mode, list: mode == 'off' ? const [] : list);
  }

  DcManagersRule copyWith({String? mode, List<String>? list}) => DcManagersRule(mode: mode ?? this.mode, list: list ?? this.list);

  /// «وحدهم/استثنِ» بلا مدير ⇒ يُرسل مطفأً (الخادم يرفضه 422 — الحفظ مقفلٌ قبله بالورقة).
  Map<String, dynamic> toJson() => mode != 'off' && list.isEmpty ? {'mode': 'off', 'list': <String>[]} : {'mode': mode, 'list': list};
}

/// «الملتزمون بالدفع»: بلا · 3 أشهر · 6 أشهر.
const List<int> dcGoodPayerChoices = [0, 3, 6];
String dcGoodPayersLabel(int m) => m == 3 ? '3 أشهر' : m == 6 ? '6 أشهر' : 'بلا';

/// أقصى ما يقبله الخادم.
const int dcSkipPackagesMax = 50;
const int dcManagersMax = 100;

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
    this.minAmount = 0,
    this.quiet = const DcQuiet(),
    this.quietNow = false,
    this.skipPackages = const [],
    this.managers = const DcManagersRule(),
    this.goodPayers = 0,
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

  /// «الحدّ الأدنى للدين» (٩ ديسمبر): لا يطفى ولا يُحذَّر من مستحقّه دونه — 0 = بلا حدّ (وخادمٌ قديم).
  final int minAmount;
  final DcQuiet quiet;

  /// اليوم (الآن) بلا إطفاء.
  final bool quietNow;

  /// «استثناء بالباقة» و«بالمدير الفرعيّ» (٩ ديسمبر، البندان ٢ و٣).
  final List<DcSkipPackage> skipPackages;
  final DcManagersRule managers;

  /// «الملتزمون بالدفع» (البند ٦): 0 بلا، أو 3/6 أشهر — من سدّد كلّ ديونه بمهلتها خلالها لا يُطفأ.
  final int goodPayers;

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
      minAmount: (_int(m['min_amount'])).clamp(0, dcMinAmountMax),
      quiet: DcQuiet.fromJson(m['quiet']),
      quietNow: m['quiet_now'] == true,
      skipPackages: [for (final x in (m['skip_packages'] is List ? m['skip_packages'] as List : const [])) DcSkipPackage.fromJson(x)]
          .whereType<DcSkipPackage>()
          .toList(),
      managers: DcManagersRule.fromJson(m['managers']),
      goodPayers: dcGoodPayerChoices.contains(_int(m['good_payers'])) ? _int(m['good_payers']) : 0,
    );
  }

  DcSettings copyWith({
    String? mode,
    Map<DcCat, int?>? kinds,
    String? reenable,
    bool? warn,
    String? scope,
    DeliveryChoice? channels,
    int? minAmount,
    DcQuiet? quiet,
    List<DcSkipPackage>? skipPackages,
    DcManagersRule? managers,
    int? goodPayers,
  }) =>
      DcSettings(
        enabled: enabled,
        mode: mode ?? this.mode,
        kinds: kinds ?? this.kinds,
        reenable: reenable ?? this.reenable,
        warn: warn ?? this.warn,
        scope: scope ?? this.scope,
        channels: channels ?? this.channels,
        appliesFromMs: appliesFromMs,
        minAmount: minAmount ?? this.minAmount,
        quiet: quiet ?? this.quiet,
        quietNow: quietNow,
        skipPackages: skipPackages ?? this.skipPackages,
        managers: managers ?? this.managers,
        goodPayers: goodPayers ?? this.goodPayers,
      );

  DcSettings withKind(DcCat c, int? days) => copyWith(kinds: {...kinds, c: days});

  /// جسم المعاينة كالموقع: التشغيل وكلّ ما بالمسودّة إلّا القناة و«أيّام بلا إطفاء» (لا تغيّران العدّ).
  Map<String, dynamic> toPreviewBody() => {
        'enabled': true,
        'mode': mode,
        'kinds': {for (final c in DcCat.values) c.name: kinds[c]},
        'reenable': reenable,
        'warn': warn,
        'scope': scope,
        'min_amount': minAmount > 0 ? minAmount : null,
        // الاستثناءان يغيّران العدّ ⇒ بالمعاينة
        'skip_packages': [for (final p in skipPackages) p.toJson()],
        'managers': managers.toJson(),
        'good_payers': goodPayers,
      };

  /// جسم الحفظ: المعاينة ومعها قناة التحذير ('auto' أو قائمة) و«أيّام بلا إطفاء».
  Map<String, dynamic> toBody() => {...toPreviewBody(), 'channels': channels.toJson(), 'quiet': quiet.toJson()};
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
    this.small = 0,
    this.skipPackage = 0,
    this.skipManager = 0,
    this.pending = 0,
    this.ceiling = 0,
    this.goodPayer = 0,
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

  /// مستحقّه دون «الحدّ الأدنى للدين» (ضمن «ضمن المهلة»).
  final int small;

  /// استُثنوا بباقتهم / بمديرهم، و«معلَّقون» لم تُقرأ باقتهم أو مديرهم بعد.
  final int skipPackage;
  final int skipManager;
  final int pending;

  /// ضمن سقفه (البند ٥) ومستثنىً لالتزامه بالدفع (البند ٦).
  final int ceiling;
  final int goodPayer;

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
      small: _int(m['small']),
      skipPackage: _int(m['skip_package']),
      skipManager: _int(m['skip_manager']),
      pending: _int(m['pending']),
      ceiling: _int(m['ceiling']),
      goodPayer: _int(m['good_payer']),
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
    this.exemptUntilMs,
    this.small = false,
    this.skip,
    this.ceiling,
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

  /// «لا يطفى حتى…» — null مع [exempt] = «أبداً».
  final int? exemptUntilMs;

  /// مستحقّه دون «الحدّ الأدنى للدين» ⇒ لا يطفى ولا يُحذَّر.
  final bool small;

  /// `unknown` = «معلَّق»: باقته/مديره لم تُقرأ بعد (المستثنى بهما لا يُعرض).
  final String? skip;

  /// «سقف دينٍ للموثوق» (البند ٥): يطفى حين يتجاوز مستحقّه هذا — null بلا سقف.
  final num? ceiling;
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
      exemptUntilMs: _ms(v['exempt_until']),
      small: v['small'] == true,
      skip: _str(v['skip']),
      ceiling: v['ceiling'] == null ? null : _num(v['ceiling']),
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
  const DcList(
      {required this.settings, required this.counts, required this.items, required this.total, required this.offset, required this.hasMore, this.routedWrites});
  final DcSettings settings;
  final DcCounts counts;
  final List<DcItem> items;

  /// عدد من بالقائمة بالمرشّح المطلوب (لا الصفحة).
  final int total;
  final int offset;
  final bool hasMore;

  /// «كل الشركات» (١٧ ديسمبر — server/debtCutoffRoutes.js): للطلب الموجَّه وحده — هل تُقبل كتابته الآن (dc_routed)؛ null = عاديّ.
  final bool? routedWrites;

  static DcList? fromJson(Object? v) {
    if (v is! Map || v['settings'] is! Map || v['counts'] is! Map || v['items'] is! List) return null;
    return DcList(
      settings: DcSettings.fromJson(v['settings']),
      counts: DcCounts.fromJson(v['counts']),
      items: [for (final x in v['items'] as List) DcItem.fromJson(x)].whereType<DcItem>().toList(),
      total: _int(v['total']),
      offset: _int(v['offset']),
      hasMore: v['has_more'] == true,
      routedWrites: v['routed_writes'] is bool ? v['routed_writes'] as bool : null,
    );
  }
}

class DcMe {
  const DcMe({
    required this.featureEnabled,
    required this.canManage,
    required this.canToggle,
    bool? canView,
    bool? canPostpone,
    bool? canCancel,
  })  : canView = canView ?? true,
        canPostpone = canPostpone ?? canToggle,
        canCancel = canCancel ?? canToggle;
  final bool featureEnabled;

  /// الإعدادات: المدير، أو الموظّف بمفتاح «تعديل الإعدادات».
  final bool canManage;

  /// الإيقاف والتشغيل و«إيقاف بتاريخ»: المدير، أو الموظّف بمفتاح «تشغيل/تعطيل حساب».
  final bool canToggle;

  /// «مواعيد الإيقاف» (١٦ ديسمبر): مفاتيح القسم — العرض، والتأجيل، وإلغاء الموعد و«لا يُوقَف». الخادم الأقدم بلاها ⇒ معناها القديم
  /// (العرض لمن يرى، والتأجيل والإلغاء بـ«تشغيل/تعطيل حساب»).
  final bool canView;
  final bool canPostpone;
  final bool canCancel;

  static DcMe? fromJson(Object? v) {
    if (v is! Map) return null;
    final toggle = v['can_toggle'] == true;
    bool? opt(String k) => v.containsKey(k) ? v[k] == true : null;
    return DcMe(
      featureEnabled: v['feature_enabled'] == true,
      canManage: v['can_manage'] == true,
      canToggle: toggle,
      canView: opt('can_view'),
      canPostpone: opt('can_postpone'),
      canCancel: opt('can_cancel'),
    );
  }
}

// ─────────────────────────── «لا يطفى» بسببٍ ومدّة (٩ ديسمبر — الخادم 0c4dcb83) ───────────────────────────

/// أقصى مدّةٍ وأطول سببٍ يقبلهما الخادم.
const int dcExemptDaysMax = 365;
const int dcExemptReasonMax = 200;

/// خيارات المدّة: «أبداً · أسبوع · شهر · 3 أشهر» (null = أبداً) — و«حتى تاريخ» بمنتقي التاريخ.
const List<int?> dcExemptChoices = [null, 7, 30, 90];

String dcExemptChoiceLabel(int? d) => switch (d) {
      null => 'أبداً',
      7 => 'أسبوع',
      30 => 'شهر',
      90 => '3 أشهر',
      _ => '$d يوماً',
    };

/// سطرٌ من قائمة «لا يطفى»: المشترك، وحتى متى (null = أبداً)، والسبب، ومن استثناه ومتى، ودينه الآن.
class DcExemptItem {
  const DcExemptItem({required this.sub, this.username, this.idx, this.name, this.reason, this.untilMs, this.by, this.atMs, this.debt = 0, this.maxDebt});
  final String sub;
  final String? username;
  final String? idx;
  final String? name;
  final String? reason;
  final int? untilMs;
  final String? by;
  final int? atMs;
  final num debt;

  /// «سقف دينٍ للموثوق»: يطفى حين يتجاوز مستحقّه هذا — null = استثناءٌ كامل.
  final num? maxDebt;

  static DcExemptItem? fromJson(Object? v) {
    if (v is! Map) return null;
    final sub = _str(v['sub']);
    if (sub == null) return null;
    return DcExemptItem(
      sub: sub,
      username: _str(v['username']),
      idx: _str(v['idx']),
      name: _str(v['name']),
      reason: _str(v['reason']),
      untilMs: _ms(v['until']),
      by: _str(v['by']),
      atMs: _ms(v['at']),
      debt: _num(v['debt']),
      maxDebt: v['max_debt'] == null ? null : _num(v['max_debt']),
    );
  }
}

/// حال مشتركٍ واحد لصفحته: مستثنىً أم لا، ومعه هل الميزة شغّالةٌ بإعدادات الصفحة.
class DcExemptOne {
  const DcExemptOne(
      {required this.sub, required this.exempt, this.untilMs, this.reason, this.by, this.atMs, required this.enabled, this.maxDebt, this.routedWrites});
  final String sub;
  final bool exempt;
  final int? untilMs;
  final String? reason;
  final String? by;
  final int? atMs;
  final bool enabled;
  final num? maxDebt;

  /// «كل الشركات» (١٧ ديسمبر — server/debtCutoffRoutes.js): للطلب الموجَّه وحده — هل تُقبل كتابته الآن (dc_routed)؛ null = عاديّ.
  final bool? routedWrites;

  static DcExemptOne? fromJson(Object? v) {
    if (v is! Map) return null;
    final sub = _str(v['sub']);
    if (sub == null) return null;
    return DcExemptOne(
      sub: sub,
      exempt: v['exempt'] == true,
      untilMs: _ms(v['until']),
      reason: _str(v['reason']),
      by: _str(v['by']),
      atMs: _ms(v['at']),
      enabled: v['enabled'] == true,
      maxDebt: v['max_debt'] == null ? null : _num(v['max_debt']),
      routedWrites: v['routed_writes'] is bool ? v['routed_writes'] as bool : null,
    );
  }
}

/// على من يُطبَّق «لا يطفى»: سطر القائمة ({sub})، أو مجموعة ({subs})، أو صفحة المشترك ({idx, username} — الخادم يختار المفتاح)، أو
/// مشتركون بالبحث دفعةً واحدة ({targets} — ٩ ديسمبر، المالك: «تحديد اكثر من شخص بنفس اللحضه يعني يضيف دفعه وحده ناس»؛ الخادم baaf17f8).
class DcExemptTarget {
  const DcExemptTarget.sub(String this.sub)
      : subs = null,
        idx = null,
        username = null,
        targets = null;
  const DcExemptTarget.many(List<String> this.subs)
      : sub = null,
        idx = null,
        username = null,
        targets = null;
  const DcExemptTarget.subscriber({this.idx, this.username})
      : sub = null,
        subs = null,
        targets = null;
  const DcExemptTarget.targets(List<({String? idx, String username})> this.targets)
      : sub = null,
        subs = null,
        idx = null,
        username = null;
  final String? sub;
  final List<String>? subs;
  final String? idx;
  final String? username;
  final List<({String? idx, String username})>? targets;

  Map<String, dynamic> toJson() => targets != null
      ? {
          'targets': [
            for (final t in targets!) {'idx': t.idx, 'username': t.username},
          ],
        }
      : subs != null
          ? {'subs': subs}
          : sub != null
              ? {'sub': sub}
              : {'idx': idx, 'username': username};
}

/// أقصى ما يُضاف بالبحث بدفعةٍ واحدة (الخادم يقبل حتى ٥٠٠).
const int dcAddMax = 50;

/// بحثٌ محلّيّ في قائمةٍ كاملة (حسابٌ لا يُرقَّم — «نطاق العرض»، أو شركةٌ بلا ترقيم): اليوزر أو الاسم يحوي النصّ بلا حالة أحرف — أوّل
/// [limit] (كصفحة الخادم).
List<({String? idx, String username, String name})> dcMatchSubscribers(List<({String? idx, String username, String name})> rows, String q, {int limit = 20}) {
  final k = q.trim().toLowerCase();
  if (k.isEmpty) return rows.take(limit).toList();
  return [
    for (final r in rows)
      if (r.username.toLowerCase().contains(k) || r.name.toLowerCase().contains(k)) r,
  ].take(limit).toList();
}

/// بحثٌ داخل قائمة «لا يطفى»: بالاسم أو اليوزر أو السبب (بلا حالة أحرف) — كالموقع.
List<DcExemptItem> dcFilterExempt(List<DcExemptItem> items, String q) {
  final k = q.trim().toLowerCase();
  if (k.isEmpty) return items;
  bool has(String? v) => (v ?? '').toLowerCase().contains(k);
  return [
    for (final x in items)
      if (has(x.name) || has(x.username) || has(x.sub) || has(x.reason)) x,
  ];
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

/// «باقاتٌ مستثناة: VIP، شركات» · «إلّا مشتركي: m1، m2» · «لمشتركي m1 وحدهم».
List<String> dcSkipLines(DcSettings s) => [
      if (s.skipPackages.isNotEmpty) 'باقاتٌ مستثناة: ${s.skipPackages.map((p) => p.name.isNotEmpty ? p.name : '#${p.id}').join('، ')}',
      if (s.managers.mode == 'except') 'إلّا مشتركي: ${s.managers.list.join('، ')}',
      if (s.managers.mode == 'only') 'لمشتركي ${s.managers.list.join('، ')} وحدهم',
    ];

/// يوم «حتى» كما يقرؤه الوكيل: نهاية اليوم (٠٠:٠٠ التالي) تُعرض يومَها لا الغد.
String dcUntilDay(int? ms) => ms == null ? '' : dcDay(ms - 1);

/// شارة المستثنى: «لا يطفى حتى 2026/12/20» أو «لا يطفى أبداً».
String dcExemptBadge(int? untilMs) => untilMs == null ? 'لا يُوقَف أبداً' : 'لا يُوقَف حتى ${dcUntilDay(untilMs)}';

/// شارة «لا يطفى» بحالها: «يطفى فوق IQD 50,000» (وحتى …) للسقف، وإلّا [dcExemptBadge].
String dcExemptBadgeOf({int? untilMs, num? maxDebt}) => maxDebt != null && maxDebt > 0
    ? 'يُوقَف فوق ${dcIqd(maxDebt)}${untilMs != null ? ' حتى ${dcUntilDay(untilMs)}' : ''}'
    : dcExemptBadge(untilMs);

/// «بلا إطفاء: الجمعة، السبت · 2026/12/25 · حتى 2026/12/20» — فارغ ⇒ ''.
String dcQuietLine(DcQuiet q) {
  final parts = <String>[
    // بترتيب العراق: السبت أوّلاً
    if (q.days.isNotEmpty) ([...q.days]..sort((a, b) => ((a + 1) % 7).compareTo((b + 1) % 7))).map((d) => _dcDayNames[d]).join('، '),
    if (q.dates.isNotEmpty) q.dates.map((d) => d.replaceAll('-', '/')).join('، '),
    if (q.untilYmd != null) 'حتى ${q.untilYmd!.replaceAll('-', '/')}',
  ];
  return parts.isEmpty ? '' : 'بلا إطفاء: ${parts.join(' · ')}';
}

/// ملخّص الإعدادات بسطر: «تفعيل: أسبوع · بيع مواد: 3 أيّام · يسألك أوّل · لا يطفى من دينه أقلّ من … · بلا إطفاء: …».
String dcSettingsLine(DcSettings s) {
  final parts = <String>[
    for (final c in const [DcCat.activation, DcCat.sale, DcCat.manual])
      if (s.kinds[c] != null) '${dcCatLabel[c]!.replaceFirst('دين ', '')}: ${dcDaysLabel(s.kinds[c])}',
  ];
  if (s.scope == 'all' && s.kinds[DcCat.old] != null) parts.add('القديم: ${dcDaysLabel(s.kinds[DcCat.old])}');
  parts.add(s.auto ? 'يوقف تلقائيّاً' : 'يسألك أوّلاً');
  if (s.minAmount > 0) parts.add('لا يُوقَف من دينه أقلّ من ${dcIqd(s.minAmount)}');
  final ql = dcQuietLine(s.quiet);
  if (ql.isNotEmpty) parts.add(ql);
  parts.addAll(dcSkipLines(s));
  if (s.goodPayers == 3 || s.goodPayers == 6) parts.add('الملتزمون بالدفع: آخر ${s.goodPayers} أشهر');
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

  /// «مواعيد الإيقاف» في «قوائم أخرى» (١٦ ديسمبر): الجواب نفسه قابلاً للاستماع — والاستماع يطلبه إن كان قديماً (كبوّابة «التمديد التلقائي»).
  static final ValueNotifier<DcMe?> gate = _DcGate();
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static const _ttl = Duration(minutes: 5);
  static const _cooldown = Duration(seconds: 30);

  static void reset() {
    _epoch++;
    last = null;
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    gate.value = null;
  }

  /// يسأل الخادم ويحفظ جوابه؛ تعذُّر السؤال يُبقي المعروف (لا يختفي الكرت بعثرة شبكة).
  static Future<DcMe?> refresh() async {
    final epoch = _epoch;
    // للمفتوحة صراحةً (١٧ ديسمبر): قسم «مواعيد الإيقاف» موجَّهاً لشركةٍ أخرى يوجّه قراءات بادئته — وهذه حالة المفتوحة وحدها
    final me = await CompanyRoute.runOpen(DebtCutoffApi.me);
    if (epoch != _epoch) return last;
    if (me != null) {
      last = me;
      _fetchedAt = DateTime.now();
      _failedAt = null;
      gate.value = me;
    } else {
      _failedAt = DateTime.now();
    }
    return last;
  }

  /// يطلبه إن كان قديماً (٥ دقائق)، ولا يعيد طلباً فشل قبل ٣٠ ثانية — للصفحة المفتوحة وحدها.
  static Future<void> ensureFresh() {
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    final at = _fetchedAt;
    if (at != null && now.difference(at) < _ttl) return Future<void>.value();
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _gateFetch(epoch)).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  /// بلا جلسةٍ (لا توكن ولا شركة مفتوحة) لا سؤال — كبوّابة «التمديد التلقائي».
  static Future<void> _gateFetch(int epoch) async {
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (epoch != _epoch) return;
    if ((token == null || token.isEmpty) && CompanyRoute.currentKey == null) return;
    await refresh();
  }
}

class _DcGate extends ValueNotifier<DcMe?> {
  _DcGate() : super(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    scheduleMicrotask(DebtCutoffState.ensureFresh);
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
  /// [idx]/[username] («كل الشركات»، ١٧ ديسمبر): مشتركٌ واحد بنافذته — الخادم يطابق idx الجسم بالنافذة و[subs] بمفتاحه.
  static Future<DcResult<DcActResult>> disable(List<String> subs, {String? idx, String? username}) =>
      _act('disable', {'subs': subs, ..._one(idx, username)}, 'disabled', 'تعذّر الإيقاف — أعد المحاولة');

  static Map<String, dynamic> _one(String? idx, String? username) => idx == null ? const {} : {'idx': idx, if (username != null) 'username': username};

  /// التشغيل لمن أوقفناه (أو حاولنا ولم يتأكّد).
  static Future<DcResult<DcActResult>> enable(List<String> subs, {String? idx, String? username}) =>
      _act('enable', {'subs': subs, ..._one(idx, username)}, 'enabled', 'تعذّر التشغيل — أعد المحاولة');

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

  /// «لا يطفى» بسببٍ ومدّة ([on]) أو رجوعه ضمن الإيقاف — [days] (١–٣٦٥) أو [until] ('YYYY-MM-DD' = حتى نهاية يومه)، وبلاهما «أبداً».
  /// ⇒ «حتى» كما حفظها الخادم (null = أبداً، أو رجع ضمن الإيقاف).
  static Future<DcResult<({bool exempt, int? untilMs, num? maxDebt, int skipped})>> exemptSet(DcExemptTarget target, bool on,
      {String? reason, int? days, String? until, int? maxDebt}) async {
    const fb = 'تعذّر الحفظ';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/exempt', data: {
        ...target.toJson(),
        'on': on,
        if (on && reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (on && until != null) 'until': until else if (on && days != null) 'days': days,
        // «سقف دينٍ للموثوق» (البند ٥) بدل الاستثناء الكامل
        if (on && maxDebt != null) 'max_debt': maxDebt,
      });
      final b = r.data ?? const {};
      if (b['success'] != true) return _refused(b, fb);
      final d = b['data'] is Map ? b['data'] as Map : const {};
      return DcResult(data: (
        exempt: d['exempt'] == true,
        untilMs: _ms(d['until']),
        maxDebt: d['max_debt'] == null ? null : _num(d['max_debt']),
        // مجموعةٌ بالبحث: من لم يُعرف مفتاحه بدفتر الصفحة (لا يُسكت عنه)
        skipped: _int(d['skipped']),
      ));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// قائمة «لا يطفى» القائمة الآن (ومنهم من لا دين عليه).
  static Future<DcResult<List<DcExemptItem>>> exemptList() async {
    const fb = 'تعذّر جلب القائمة';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/exempt');
      final b = r.data ?? const {};
      final d = b['data'];
      if (b['success'] != true || d is! Map || d['items'] is! List) return _refused(b, fb);
      return DcResult(data: [for (final x in d['items'] as List) DcExemptItem.fromJson(x)].whereType<DcExemptItem>().toList());
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// حال مشتركٍ واحد لصفحته (بـidx واليوزر — الخادم يختار مفتاح دفتر الصفحة).
  static Future<DcResult<DcExemptOne>> exemptOne({String? idx, String? username}) async {
    const fb = 'تعذّرت القراءة';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/exempt/sub', queryParameters: {'idx': idx ?? '', 'username': username ?? ''});
      final b = r.data ?? const {};
      final one = DcExemptOne.fromJson(b['data']);
      if (b['success'] != true || one == null) return _refused(b, fb);
      return DcResult(data: one);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// «أضف مشتركين بالبحث» لقائمة «لا يطفى» (البند ١): بحث الشركة نفسه (صفحةٌ من ٢٠) ⇒ [(idx, username, name)].
  ///
  /// ٩ ديسمبر (بلاغ المالك بصورة: «نطاق العرض مفعّلٌ لهذا الحساب — تُعرض القائمة الكاملة» بدل النتائج): حسابٌ بـ«نطاق العرض» يخفي مدراء لا
  /// يُرقَّم — الخادم يرفض الصفحة (409 PAGED_SCOPE)، فالبحث يجري هنا في **قائمته الكاملة** نفسها التي تعرضها شاشة المشتركين
  /// ([SubscribersApi.loadAll] بذاكرتها — فلا جلبٌ جديد مع كلّ حرف). وشركةٌ تردّ قائمتها كاملةً بلا ترقيم (paged ليست true) يُبحث فيها
  /// هنا كذلك؛ والمرقَّمة صفوفها كما بحثها الخادم.
  static Future<DcResult<List<({String? idx, String username, String name})>>> searchSubscribers(String q) async {
    const fb = 'تعذّر البحث — أعد المحاولة';
    try {
      // للصفحة المفتوحة صراحةً (مسارات الميزة لصفحة الجلسة): لا يأخذ وجهة قسم «المشتركين» الموجَّه لشركةٍ أخرى بـ«كل الشركات»
      final r = await CompanyRoute.runOpen(
          () => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/subscribers', queryParameters: {'page': 1, 'size': 20, 'tab': 'all', 'q': q}));
      final b = r.data ?? const {};
      if (b['success'] == true && b['data'] is List) {
        final rows = [
          for (final x in b['data'] as List)
            if (x is Map && _str(x['username']) != null)
              (
                idx: _str(x['idx']),
                username: _str(x['username'])!,
                name: '${_str(x['firstname']) ?? ''} ${_str(x['lastname']) ?? ''}'.trim(),
              ),
        ];
        return DcResult(data: b['paged'] == true ? rows : dcMatchSubscribers(rows, q));
      }
      if (b['code'] == 'PAGED_SCOPE') {
        final all = await CompanyRoute.runOpen(SubscribersApi.loadAll);
        if (all == null) return DcResult(message: SubscribersApi.lastListError ?? fb);
        return DcResult(data: dcMatchSubscribers([for (final s in all) (idx: s.idx, username: s.username, name: s.fullName.trim())], q));
      }
      return _refused(b, fb);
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

/// «كل الشركات» (١٧ ديسمبر): نداءٌ لشركة [key] صراحةً (قسم «إيقاف المدينين» الموجَّه وما يفتحه من أوراقٍ وشاشات — ليست تحته في
/// الشجرة فتُمرَّر لها)؛ و[key] null ⇒ النداء كما هو حرفاً.
Future<T> dcAt<T>(String? key, Future<T> Function() body) => key == null ? body() : CompanyRoute.run(key, body);
