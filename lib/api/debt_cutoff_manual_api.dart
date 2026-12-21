import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';
import 'debt_cutoff_api.dart' show DcResult, dcIqd;
import '../services/auth_storage.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// «إيقاف بتاريخ» (١٠ ديسمبر ٢٠٢٦ — المالك: «تضيف زر الايقاف اليدوي … يقدر يحدد تاريخ ايقاف للمشترك اللي عليه دين مباشرة … ينقر على
/// الزر المزيد … يطلع له يحدده … الميزة تنضاف مرة واحدة، من الميزة تشتغل او يلغيها تنتهي بعد ما تتكرر»؛ ثمّ «نضيف لهم قسم … واحد مسوي فد
/// 10 يوزر يريد يعرف … او فد شي يبين انه هذا اليوزر عليه جدول تايمر مؤقت راح يطفى للدين»).
///
/// موعدٌ واحد لمشترك: بالموعد يقرأ الخادم دينه لحظتها — عليه دين ⇒ يطفيه بمسار «إيقاف المدينين» نفسه (ويرجع يشتغل حين يسدّد بإعداد
/// الوكيل)، سدّد كلّه ⇒ «سدّد قبل الموعد» ولا يطفى. بعد التنفيذ أو الإلغاء ينتهي — لا يتكرّر.
///
/// عقد الخادم (`server/debtCutoffManual.js`):
///   GET    /api/v2/debt-cutoff/manual            → {success, supported, items:[…pending], history:[…آخر 50], counts:{pending, done, paid, cancelled, failed}}
///   GET    /api/v2/debt-cutoff/manual/sub        ?idx=&username= → {success, supported, item|null}
///   POST   /api/v2/debt-cutoff/manual            {idx, username, run_at(ms), warn} → {success, item}
///   DELETE /api/v2/debt-cutoff/manual/:id        → {success}
enum DcManualStatus { pending, done, paid, cancelled, failed, missed }

/// نوع الموعد (١٤ ديسمبر — «موعد التسديد»): «يُوقَف» (كـ«إيقاف بتاريخ») أو «تذكير فقط» (تذكيرٌ يوم الموعد ثمّ كلّ ٣ أيّام، ٣ مرّات، بلا إيقاف).
/// الخادم الأقدم لا يقولها ⇒ «يُوقَف».
enum DcmMode { disable, remind }

DcManualStatus? _status(Object? v) => switch (v?.toString()) {
      'pending' => DcManualStatus.pending,
      'done' => DcManualStatus.done,
      'paid' => DcManualStatus.paid,
      'cancelled' => DcManualStatus.cancelled,
      'failed' => DcManualStatus.failed,
      'missed' => DcManualStatus.missed,
      _ => null,
    };

int? _ms(Object? v) {
  if (v == null) return null;
  if (v is num) return v.round();
  return int.tryParse(v.toString());
}

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

/// موعد إيقافٍ واحد.
class DcManual {
  const DcManual({
    required this.id,
    required this.username,
    required this.runAtMs,
    required this.status,
    this.idx,
    this.name,
    this.warn = true,
    this.debt,
    this.doneAtMs,
    this.message,
    this.createdBy,
    this.mode = DcmMode.disable,
    this.source,
    this.dueAtMs,
    this.reminds = 0,
  });

  final int id;

  /// «موعد التسديد» (١٤ ديسمبر): نوعه، ومصدره ('due' = من نافذة التجديد)، وموعد التسديد الأصليّ ([runAtMs] يتقدّم مع كلّ تذكير)،
  /// وكم تذكيراً أُرسل.
  final DcmMode mode;
  final String? source;
  final int? dueAtMs;
  final int reminds;
  bool get remind => mode == DcmMode.remind;
  bool get fromDue => source == 'due';
  final String? idx;
  final String username;

  /// الاسم العربيّ إن عُرف (الخادم يضعه)، وإلّا اليوزر.
  final String? name;
  final int runAtMs;
  final bool warn;
  final DcManualStatus status;

  /// دينه وقت الضبط (للمعلّق) أو وقت التنفيذ (للمنتهي).
  final num? debt;
  final int? doneAtMs;
  final String? message;
  final String? createdBy;

  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : username;
  bool get pending => status == DcManualStatus.pending;

  static DcManual? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = _ms(v['id']);
    final user = _str(v['username']);
    final at = _ms(v['run_at']);
    final st = _status(v['status']);
    if (id == null || user == null || at == null || st == null) return null;
    final debt = v['debt'];
    return DcManual(
      id: id,
      idx: _str(v['idx']),
      username: user,
      name: _str(v['name']),
      runAtMs: at,
      warn: v['warn'] != false,
      status: st,
      debt: debt is num ? debt : num.tryParse('${debt ?? ''}'),
      doneAtMs: _ms(v['done_at']),
      message: _str(v['message']),
      createdBy: _str(v['created_by']),
      mode: v['mode'] == 'remind' ? DcmMode.remind : DcmMode.disable,
      source: _str(v['source']),
      dueAtMs: _ms(v['due_at']),
      reminds: _ms(v['reminds']) ?? 0,
    );
  }
}

class DcManualList {
  const DcManualList({required this.supported, required this.items, required this.history, required this.counts});
  final bool supported;

  /// المعلّقة، الأقرب موعداً أوّلاً.
  final List<DcManual> items;

  /// آخر ما انتهى (طُفي · سدّد قبله · ألغيته · تعذّر · فات)، الأحدث أوّلاً.
  final List<DcManual> history;
  final Map<String, int> counts;

  static DcManualList fromJson(Map body) {
    List<DcManual> list(Object? v) => [
          for (final x in (v is List ? v : const []))
            if (DcManual.fromJson(x) case final m?) m,
        ];
    final c = body['counts'] is Map ? body['counts'] as Map : const {};
    return DcManualList(
      supported: body['supported'] != false,
      items: list(body['items'])..sort((a, b) => a.runAtMs.compareTo(b.runAtMs)),
      history: list(body['history'])..sort((a, b) => (b.doneAtMs ?? b.runAtMs).compareTo(a.doneAtMs ?? a.runAtMs)),
      counts: {for (final e in c.entries) e.key.toString(): (_ms(e.value) ?? 0)},
    );
  }
}

/// علامات المؤقّت لقائمة المشتركين وصفحة المشترك: idx/اليوزر ⇒ موعده المعلّق. تُقرأ مرّةً وتُحدَّث بعد كلّ ضبطٍ أو إلغاء.
class DcManualMarks {
  DcManualMarks._();

  static final ValueNotifier<Map<String, DcManual>> current = ValueNotifier(const {});
  static int _epoch = 0;
  static DateTime? _at;

  /// «كل الشركات» (٢١ ديسمبر — المالك: «بالرموز مال مؤقت والمجدولات… لازم تعممها»): مواعيد كلّ شركةٍ بمفتاحها — تملؤها قراءتها الموجَّهة
  /// (`SubscriberMarks.warmCompanies`). صفّ «كل الشركات» يأخذ مواعيد شركته وحدها: idx يتكرّر بين الشركات.
  static final ValueNotifier<Map<String, Map<String, DcManual>>> companies = ValueNotifier(const {});

  /// ما تُعيد الكروت رسمها معه: مواعيد المفتوحة وكلّ شركة.
  static final Listenable changes = Listenable.merge([current, companies]);

  static void reset() {
    _epoch++;
    _at = null;
    current.value = const {};
    companies.value = const {};
  }

  /// موعد [idx] أو [username] المعلّق، إن وُجد.
  static DcManual? of({String? idx, String? username}) => _pick(current.value, idx: idx, username: username);

  /// موعد صفٍّ بشركته: بمفتاحٍ ⇒ مواعيد تلك الشركة وحدها (لم تُقرأ بعد ⇒ لا شيء)؛ بلا مفتاح ⇒ المفتوحة ([of]).
  static DcManual? ofFor(String? key, {String? idx, String? username}) {
    if (key == null) return of(idx: idx, username: username);
    final m = companies.value[key];
    return m == null ? null : _pick(m, idx: idx, username: username);
  }

  static DcManual? _pick(Map<String, DcManual> m, {String? idx, String? username}) =>
      (idx != null ? m['i:$idx'] : null) ?? (username != null ? m['u:${username.toLowerCase()}'] : null);

  static Map<String, DcManual> _indexOf(List<DcManual> pending) => {
        for (final x in pending)
          if (x.pending) ...{
            if (x.idx != null) 'i:${x.idx}': x,
            'u:${x.username.toLowerCase()}': x,
          },
      };

  static void put(List<DcManual> pending) {
    current.value = _indexOf(pending);
    _at = DateTime.now();
  }

  /// مواعيد الشركة [key] من قراءتها الموجَّهة.
  static void putFor(String key, List<DcManual> pending) => companies.value = {...companies.value, key: _indexOf(pending)};

  /// تبديل شركةٍ أو خروج: لا يرث أحدٌ مواعيد شركات سابقه.
  static void resetCompanies() => companies.value = const {};

  /// يقرأ المعلّقة (مرّةً بالدقيقة ما لم [force]).
  static Future<void> load({bool force = false}) async {
    if (!force && _at != null && DateTime.now().difference(_at!) < const Duration(minutes: 1)) return;
    final epoch = _epoch;
    // بلا جلسةٍ لا طلب (كبوّابات الأقسام) — القائمة تطلبها الآن بفتحها ([SubscriberMarks.warm]، ٢١ ديسمبر)
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (epoch != _epoch) return;
    if ((token == null || token.isEmpty) && CompanyRoute.currentKey == null) return;
    // علامات قائمة المفتوحة — لها صراحةً (قسمٌ موجَّه مفتوحٌ تحت لا يبدّلها بمواعيد شركةٍ أخرى)
    final r = await CompanyRoute.runOpen(() => DebtCutoffManualApi.list());
    if (epoch != _epoch || !r.ok) return;
    put(r.data!.items);
  }
}

class DebtCutoffManualApi {
  DebtCutoffManualApi._();

  static const _base = '/api/v2/debt-cutoff/manual';

  static DcResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final body = e.response?.data;
      if (body is Map) return DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());
      return DcResult<T>(message: fallback);
    }
    if (!kReleaseMode) debugPrint('🔴 debt-cutoff manual: $e');
    return DcResult<T>(message: fallback);
  }

  /// ?with=remind: ومعها مواعيد «تذكير فقط» بنوعها (بلاها يخفيها الخادم عن العميل القديم).
  static const _withRemind = {'with': 'remind'};

  static Future<DcResult<DcManualList>> list() async {
    const fb = 'تعذّر جلب مواعيد الإيقاف';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base, queryParameters: _withRemind);
      final b = r.data ?? const {};
      if (b['success'] != true) return DcResult(message: b['message']?.toString() ?? fb, code: b['code']?.toString());
      return DcResult(data: DcManualList.fromJson(b));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// موعد مشتركٍ واحد: (supported، الموعد المعلّق أو null، و«كل الشركات»: هل تُقبل الكتابة الموجَّهة — null = طلبٌ عاديّ).
  static Future<DcResult<({bool supported, DcManual? item, bool? routedWrites})>> forSub({String? idx, required String username}) async {
    const fb = 'تعذّرت القراءة';
    try {
      final r = await ApiClient.dio
          .get<Map<String, dynamic>>('$_base/sub', queryParameters: {'idx': idx ?? '', 'username': username, ..._withRemind});
      final b = r.data ?? const {};
      if (b['success'] != true) return DcResult(message: b['message']?.toString() ?? fb, code: b['code']?.toString());
      return DcResult(data: (
        supported: b['supported'] != false,
        item: DcManual.fromJson(b['item']),
        routedWrites: b['routed_writes'] is bool ? b['routed_writes'] as bool : null,
      ));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<DcManual>> schedule({String? idx, required String username, required int runAtMs, required bool warn}) async {
    const fb = 'تعذّر حفظ الموعد — أعد المحاولة';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(_base, data: {'idx': idx, 'username': username, 'run_at': runAtMs, 'warn': warn});
      final b = r.data ?? const {};
      final item = DcManual.fromJson(b['item']);
      if (b['success'] != true || item == null) return DcResult(message: b['message']?.toString() ?? fb, code: b['code']?.toString());
      return DcResult(data: item);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<bool>> cancel(int id) async {
    const fb = 'تعذّر الإلغاء — أعد المحاولة';
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('$_base/$id');
      final b = r.data ?? const {};
      if (b['success'] != true) return DcResult(message: b['message']?.toString() ?? fb, code: b['code']?.toString());
      return const DcResult(data: true);
    } catch (e) {
      return _fail(e, fb);
    }
  }
}

// ─────────────────────────── نصوص ───────────────────────────

DateTime _bg(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));
String _two(int n) => n.toString().padLeft(2, '0');

/// «2026/12/15 · 10:00» بتوقيت بغداد (الأرقام لا أسماء الأشهر — قاعدة التواريخ).
String dcmWhen(int ms) {
  final d = _bg(ms);
  return '${d.year}/${_two(d.month)}/${_two(d.day)} · ${_two(d.hour)}:${_two(d.minute)}';
}

/// «12/15» للشارة الصغيرة بالقائمة.
String dcmShort(int ms) {
  final d = _bg(ms);
  return '${_two(d.month)}/${_two(d.day)}';
}

/// الباقي بالأيّام التقويميّة لبغداد: «اليوم» · «غداً» · «بعد يومين / 5 أيام / 12 يوماً».
String dcmLeft(int ms, {DateTime? now}) {
  int day(DateTime t) => (t.toUtc().millisecondsSinceEpoch + 3 * 3600000) ~/ 86400000;
  final n = now ?? DateTime.now();
  final d = day(DateTime.fromMillisecondsSinceEpoch(ms)) - day(n);
  if (d <= 0) return tl('اليوم');
  if (d == 1) return tl('غداً');
  return tl('بعد {0}', [arDays(d)]);
}

/// «2026/12/20» بتوقيت بغداد (بلا ساعة — موعد التسديد يومٌ).
String dcmDate(int ms) {
  final d = _bg(ms);
  return '${d.year}/${_two(d.month)}/${_two(d.day)}';
}

/// سطر المؤقّت: «يُوقَف 2026/12/15 · 10:00 — بعد 5 أيّام»؛ و«تذكير فقط»: «تذكير فقط بالتسديد 2026/12/20 — بعد 7 أيام» ثمّ بعد أوّل
/// تذكير «تذكير فقط — التذكير 2 من 3 يوم 2026/12/23».
String dcmTimerLine(DcManual m, {DateTime? now}) {
  if (!m.remind) return tl('يُوقَف {0} — {1}', [dcmWhen(m.runAtMs), dcmLeft(m.runAtMs, now: now)]);
  if (m.reminds <= 0) return tl('تذكير فقط بالتسديد {0} — {1}', [dcmDate(m.runAtMs), dcmLeft(m.runAtMs, now: now)]);
  return tl('تذكير فقط — التذكير {0} من {1} يوم {2}', [m.reminds + 1, dcmRemindTimes, dcmDate(m.runAtMs)]);
}

/// عدد تذكيرات «تذكير فقط» (الخادم: REMIND_TIMES).
const int dcmRemindTimes = 3;

/// نتيجة موعدٍ انتهى، بكلمات الوكيل.
String dcmResult(DcManual m) => m.remind
    ? switch (m.status) {
        DcManualStatus.done => tl('أُرسلت تذكيرات التسديد — بلا إيقاف'),
        DcManualStatus.paid => tl('سدّد — توقّف التذكير'),
        DcManualStatus.cancelled => tl('أُلغي'),
        DcManualStatus.failed => m.message ?? tl('توقّف التذكير'),
        DcManualStatus.missed => tl('توقّف التذكير'),
        DcManualStatus.pending => dcmTimerLine(m),
      }
    : switch (m.status) {
        DcManualStatus.done => m.debt != null ? tl('أُوقف — دينه {0}', [dcIqd(m.debt!)]) : tl('أُوقف'),
        DcManualStatus.paid => tl('سدّد قبل الموعد — لم يُوقَف'),
        DcManualStatus.cancelled => tl('أُلغي'),
        DcManualStatus.failed => m.message ?? tl('لم تستجب الشركة — لم يُوقَف'),
        DcManualStatus.missed => tl('فات موعده — لم يُوقَف'),
        DcManualStatus.pending => dcmTimerLine(m),
      };
