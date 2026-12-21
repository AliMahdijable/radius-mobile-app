import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import '../services/permissions_service.dart';
import 'api_client.dart';
import 'company_route.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التعطيل المجدول» (١٢ ديسمبر ٢٠٢٦ — الخادم server/disableSchedule.js، الهجرة 180؛ المالك: «ميزه جديده تعطيل المجدول فكرته اكو
/// وكلاء يطلبون منهم مشتركينهم يوقفون النت الخط بفتره الى فتره معينه وبشكل دوري او محدد بيوم» ثمّ «انته عممه كبل واختبره وابدي
/// بدقة»). جدولٌ واحد لكلّ مشترك: يوميّاً · أيّام محدّدة · مرّة واحدة، و«حتى تاريخ» — بتوقيت بغداد. الخادم يعطّل الحساب ويفصل
/// جلسته ببداية الفترة ويشغّله بنهايتها، ولا يشغّل إلّا ما عطّله هو. نصوص المعاينة هنا نسخةٌ حرفيّة من نصوص الخادم (summaryText /
/// noticeText / clockAr)، والحالة نفسها (stateText) من الخادم وحده.

const String kDsPerm = 'subscribers.toggle';
const int kDsMinSpanMin = 15;
const int kDsMaxOnceDays = 31;
const _bag = Duration(hours: 3);

enum DsKind { daily, weekly, once }

extension DsKindX on DsKind {
  String get wire => switch (this) { DsKind.daily => 'daily', DsKind.weekly => 'weekly', DsKind.once => 'once' };
  static DsKind of(Object? v) => switch ('$v') { 'weekly' => DsKind.weekly, 'once' => DsKind.once, _ => DsKind.daily };
}

class DsItem {
  const DsItem({
    required this.id,
    required this.idx,
    this.username,
    this.name,
    this.family,
    required this.kind,
    this.days = const [],
    this.start,
    this.end,
    this.fromMs,
    this.toMs,
    this.until,
    this.notify = false,
    required this.status,
    required this.state,
    required this.stateText,
    required this.summary,
    this.disabledNow = false,
    this.windowToMs,
    this.nextFromMs,
    this.lastError,
  });

  final int id;
  final String idx;
  final String? username;
  final String? name;
  final String? family;
  final DsKind kind;
  final List<int> days;

  /// «HH:MM» (يوميّاً/أيّام).
  final String? start;
  final String? end;

  /// المرّة الواحدة بالملّي.
  final int? fromMs;
  final int? toMs;
  final String? until;
  final bool notify;

  /// active · stopping · stopped · done · gone
  final String status;

  /// waiting · disabled · disabling · disable_failing · enabling · enable_failing · untouched · skipped · stopping · stopped · done · gone
  final String state;
  final String stateText;
  final String summary;
  final bool disabledNow;
  final int? windowToMs;
  final int? nextFromMs;
  final String? lastError;

  /// الاسم كما يُعرض: العربيّ ثمّ اليوزر ثمّ الرقم.
  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : ((username ?? '').trim().isNotEmpty ? username!.trim() : idx);

  /// الجدول فعّال (يُعدَّل ويُوقَف).
  bool get isLive => status == 'active' || status == 'stopping';

  /// «شغّله الآن» يفيد: داخل فترةٍ عطّلناه فيها أو نعطّله.
  bool get canResume => status == 'active' && (state == 'disabled' || state == 'disabling' || state == 'disable_failing');

  static String? _s(Object? v) => v == null ? null : ('$v'.trim().isEmpty ? null : '$v'.trim());
  static int? _i(Object? v) => v is num ? v.round() : (v is String ? int.tryParse(v) : null);

  factory DsItem.fromJson(Map<String, dynamic> j) => DsItem(
        id: _i(j['id']) ?? 0,
        idx: '${j['idx'] ?? ''}',
        username: _s(j['username']),
        name: _s(j['name']),
        family: _s(j['family']),
        kind: DsKindX.of(j['kind']),
        days: [if (j['days'] is List) for (final d in j['days'] as List) if (_i(d) != null) _i(d)!],
        start: _s(j['start']),
        end: _s(j['end']),
        fromMs: _i(j['from_ms']),
        toMs: _i(j['to_ms']),
        until: _s(j['until']),
        notify: j['notify'] == true,
        status: _s(j['status']) ?? 'active',
        state: _s(j['state']) ?? 'waiting',
        stateText: _s(j['state_text']) ?? '',
        summary: _s(j['summary']) ?? '',
        disabledNow: j['disabled_now'] == true,
        windowToMs: _i(j['window_to_ms']),
        nextFromMs: _i(j['next_from_ms']),
        lastError: _s(j['last_error']),
      );
}

class DsList {
  const DsList({required this.available, required this.supported, this.reason, this.items = const []});

  /// المفتاح مفتوحٌ للصفحة.
  final bool available;

  /// شركة الصفحة تسمح (فايبر اكس والوطنيّ لا).
  final bool supported;
  final String? reason;
  final List<DsItem> items;

  bool get usable => available && supported;

  /// ردّ الخادم: { success, data: { available, supported, reason, items } }.
  factory DsList.fromJson(Map<String, dynamic>? body) {
    final d = body?['data'];
    final m = d is Map ? Map<String, dynamic>.from(d) : const <String, dynamic>{};
    final raw = m['items'];
    return DsList(
      available: m['available'] == true,
      supported: m['supported'] != false,
      reason: m['reason'] is String && (m['reason'] as String).isNotEmpty ? m['reason'] as String : null,
      items: [if (raw is List) for (final r in raw) if (r is Map) DsItem.fromJson(Map<String, dynamic>.from(r))],
    );
  }
}

class DsResult<T> {
  const DsResult({required this.ok, this.data, this.code, this.message, this.extra});
  final bool ok;
  final T? data;
  final String? code;
  final String? message;

  /// الحفظ: notice ({sent, via}) · التشغيل/الإيقاف: result.
  final Map<String, dynamic>? extra;
}

/// جسم الحفظ (PUT) — كما يقبله parseInput بالخادم.
class DsBody {
  const DsBody({
    required this.username,
    this.name,
    this.phone,
    required this.kind,
    this.start,
    this.end,
    this.days = const [],
    this.until,
    this.fromMs,
    this.toMs,
    this.notify = false,
  });
  final String username;
  final String? name;
  final String? phone;
  final DsKind kind;
  final String? start;
  final String? end;
  final List<int> days;
  final String? until;
  final int? fromMs;
  final int? toMs;
  final bool notify;

  Map<String, dynamic> toJson() => {
        'username': username,
        'name': name,
        'phone': phone,
        'notify': notify,
        'kind': kind.wire,
        if (kind == DsKind.once) ...{'from': fromMs, 'to': toMs} else ...{'start': start, 'end': end, 'days': days, 'until': until},
      };
}

class DisableScheduleApi {
  DisableScheduleApi._();
  static const _base = '/api/v2/disable-schedules';

  static DsResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final b = e.response?.data;
      if (b is Map) {
        final msg = b['message'];
        return DsResult<T>(ok: false, code: b['code'] is String ? b['code'] as String : null, message: msg is String && msg.trim().isNotEmpty ? msg : fallback);
      }
    }
    if (kDebugMode) debugPrint('disable-schedule: $e');
    return DsResult<T>(ok: false, message: fallback);
  }

  /// ردٌّ بلا success (الـ4xx ردٌّ عاديّ هنا — ApiClient يقبل ما دون 500) ⇒ رسالة الخادم ورمزه.
  static DsResult<T>? _refused<T>(Map<String, dynamic>? b, String fallback) {
    if (b != null && b['success'] == true) return null;
    final msg = b?['message'];
    return DsResult<T>(ok: false, code: b?['code'] is String ? b!['code'] as String : null, message: msg is String && msg.trim().isNotEmpty ? msg : fallback);
  }

  static Future<DsResult<DsList>> list({String? idx}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base, queryParameters: idx == null ? null : {'idx': idx});
      final no = _refused<DsList>(r.data, tl('تعذّرت قراءة جداول التعطيل — أعد المحاولة'));
      if (no != null) return no;
      return DsResult(ok: true, data: DsList.fromJson(r.data));
    } catch (e) {
      return _fail(e, tl('تعذّرت قراءة جداول التعطيل — أعد المحاولة'));
    }
  }

  /// هل الميزة مفتوحة للصفحة وشركتها تسمح — طلبٌ خفيف بلا صفوف (?idx=-). null = تعذّر.
  static Future<DsList?> probe() async {
    final r = await list(idx: '-');
    return r.ok ? r.data : null;
  }

  static Future<DsResult<DsItem>> save(String idx, DsBody body) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}', data: body.toJson());
      final no = _refused<DsItem>(r.data, tl('تعذّر الحفظ — أعد المحاولة'));
      if (no != null) return no;
      final d = r.data?['data'];
      final item = d is Map ? d['item'] : null;
      if (item is! Map) return DsResult(ok: false, message: tl('تعذّر الحفظ — أعد المحاولة'));
      DisableScheduleState.touched();
      final notice = d is Map && d['notice'] is Map ? Map<String, dynamic>.from(d['notice'] as Map) : null;
      return DsResult(ok: true, data: DsItem.fromJson(Map<String, dynamic>.from(item)), extra: notice);
    } catch (e) {
      return _fail(e, tl('تعذّر الحفظ — أعد المحاولة'));
    }
  }

  static Future<DsResult<DsItem>> _act(Future<Response<Map<String, dynamic>>> Function() call) async {
    try {
      final r = await call();
      final no = _refused<DsItem>(r.data, tl('تعذّر — أعد المحاولة'));
      if (no != null) return no;
      final d = r.data?['data'];
      final item = d is Map ? d['item'] : null;
      if (item is! Map) return DsResult(ok: false, message: tl('تعذّر — أعد المحاولة'));
      DisableScheduleState.touched();
      return DsResult(ok: true, data: DsItem.fromJson(Map<String, dynamic>.from(item)), extra: {'result': d is Map ? '${d['result'] ?? ''}' : ''});
    } catch (e) {
      return _fail(e, tl('تعذّر — أعد المحاولة'));
    }
  }

  /// «شغّله الآن»: يتخطّى هذه الفترة، ويشغّله إن كنّا عطّلناه.
  static Future<DsResult<DsItem>> resume(String idx) =>
      _act(() => ApiClient.dio.post<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}/resume', data: const <String, dynamic>{}));

  /// إيقاف الجدول: يشغّله إن كنّا عطّلناه، ثمّ «موقوف».
  static Future<DsResult<DsItem>> stop(String idx) => _act(() => ApiClient.dio.delete<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}'));
}

/* ───────────────────────── الوقت والنصوص (نسخة الخادم حرفاً) ───────────────────────── */

const _daysAr = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _dayShort = ['أحد', 'إثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت'];

/// أسبوع العراق: السبت أوّلاً (ترتيب الأزرار وحده — الإرسال والنصوص بترتيب الخادم 0=الأحد).
const List<int> kDsWeekOrder = [6, 0, 1, 2, 3, 4, 5];

String dsDayShort(int d) => tl(_dayShort[d % 7]);
String _dayName(int d) => tl(_daysAr[d % 7]);
String _pad(int n) => n.toString().padLeft(2, '0');

/// «HH:MM» ⇒ دقائق اليوم، أو null.
int? dsHmToMin(String? v) {
  final m = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch((v ?? '').trim());
  return m == null ? null : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
}

String dsMinToHm(int min) => '${_pad((min ~/ 60) % 24)}:${_pad(min % 60)}';

/// «12:00 منتصف الليل» · «12:00 ظهراً» · «6:05 صباحاً» · «11:59 مساءً»
String dsClockAr(int min) {
  final m = ((min % 1440) + 1440) % 1440;
  if (m == 0) return tl('12:00 منتصف الليل');
  if (m == 720) return tl('12:00 ظهراً');
  final h = m ~/ 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  final hm = '$h12:${_pad(m % 60)}';
  return h < 12 ? tl('{0} صباحاً', [hm]) : tl('{0} مساءً', [hm]);
}

DateTime _bagOf(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(_bag);

/// «YYYY-MM-DD» ⇒ منتصف ليل بغداد بالملّي، أو null لتاريخٍ غير صحيح.
int? dsYmdStart(String? ymd) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch((ymd ?? '').trim());
  if (m == null) return null;
  final y = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), d = int.parse(m.group(3)!);
  final t = DateTime.utc(y, mo, d);
  if (t.year != y || t.month != mo || t.day != d) return null;
  return t.millisecondsSinceEpoch - _bag.inMilliseconds;
}

/// تاريخ وساعة بتوقيت بغداد ⇒ ملّي.
int dsBagMs(DateTime day, int minOfDay) =>
    DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch - _bag.inMilliseconds + minOfDay * 60000;

/// اليوم (بتوقيت بغداد) الذي فيه [ms] — تاريخٌ بلا ساعة.
DateTime dsBagDay(int ms) {
  final b = _bagOf(ms);
  return DateTime(b.year, b.month, b.day);
}

int dsBagMinOf(int ms) {
  final b = _bagOf(ms);
  return b.hour * 60 + b.minute;
}

String dsYmd(DateTime d) => '${d.year}-${_pad(d.month)}-${_pad(d.day)}';

String _dateAr(int ms) {
  final b = _bagOf(ms);
  return '${b.year}/${b.month}/${b.day}';
}

String _ymdAr(String ymd) {
  final t = dsYmdStart(ymd);
  return t == null ? ymd : _dateAr(t + 12 * 3600000);
}

/// «2026/12/20 الساعة 4:00 مساءً»
String dsStampAr(int ms) => tl('{0} الساعة {1}', [_dateAr(ms), dsClockAr(dsBagMinOf(ms))]);

String _listAr(List<String> names) {
  if (names.length <= 1) return names.join();
  if (AppLang.english) return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  return '${names.sublist(0, names.length - 1).join(' و')} و${names.last}';
}

String dsDaysAr(List<int> days) => _listAr([for (final d in ([...days]..sort())) _dayName(d)]);

/// الجدول المطبَّع (كـnormOf بالخادم).
class DsSched {
  const DsSched({required this.kind, this.days = const [], this.start, this.end, this.from, this.to, this.until});
  final DsKind kind;
  final List<int> days;
  final int? start;
  final int? end;
  final int? from;
  final int? to;
  final String? until;
}

/// «يوميّاً من 12:00 منتصف الليل حتى 6:00 صباحاً — حتى 2026/12/31» (summaryText الخادم)
String dsSummaryText(DsSched s) {
  if (s.kind == DsKind.once) return tl('من {0} حتى {1}', [dsStampAr(s.from ?? 0), dsStampAr(s.to ?? 0)]);
  final span = tl('من {0} حتى {1}', [dsClockAr(s.start ?? 0), dsClockAr(s.end ?? 0)]);
  final head = s.kind == DsKind.daily ? tl('يوميّاً') : tl('أيّام {0}', [dsDaysAr(s.days)]);
  final until = s.until != null ? ' ${tl('— حتى {0}', [_ymdAr(s.until!)])}' : '';
  return '$head $span$until';
}

/// رسالة المشترك — حرفيّاً كما يرسلها الخادم (noticeText). عربيّةٌ دائماً: تصل المشترك لا الوكيل.
String dsNoticeText(DsSched s) {
  const back = 'ويعود تلقائيّاً بعدها.';
  String stamp(int ms) {
    final b = _bagOf(ms);
    final m = b.hour * 60 + b.minute;
    return '${_dateAr(ms)} الساعة ${_clockArPlain(m)}';
  }

  if (s.kind == DsKind.once) return 'بناءً على طلبك، سيتوقّف الإنترنت لديك من ${stamp(s.from ?? 0)} حتى ${stamp(s.to ?? 0)}، $back';
  final when = s.kind == DsKind.daily ? 'يوميّاً' : 'أيّام ${_listArPlain([for (final d in ([...s.days]..sort())) _daysAr[d % 7]])}';
  final until = s.until != null ? ' حتى تاريخ ${_ymdArPlain(s.until!)}' : '';
  return 'بناءً على طلبك، سيتوقّف الإنترنت لديك $when من الساعة ${_clockArPlain(s.start ?? 0)} حتى ${_clockArPlain(s.end ?? 0)}$until، $back';
}

// العربيّ وحده (رسالة المشترك لا تُترجم مع لغة الوكيل).
String _clockArPlain(int min) {
  final m = ((min % 1440) + 1440) % 1440;
  if (m == 0) return '12:00 منتصف الليل';
  if (m == 720) return '12:00 ظهراً';
  final h = m ~/ 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${_pad(m % 60)} ${h < 12 ? 'صباحاً' : 'مساءً'}';
}

String _listArPlain(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(' و')} و${names.last}';
}

String _ymdArPlain(String ymd) {
  final t = dsYmdStart(ymd);
  return t == null ? ymd : _dateAr(t + 12 * 3600000);
}

/* ───────────────────────── النافذة: المسودّة والتحقّق ───────────────────────── */

class DsDraft {
  DsDraft({
    this.kind = DsKind.daily,
    this.start = 0,
    this.end = 360,
    List<int>? days,
    this.untilOn = false,
    this.until,
    required this.fromDay,
    required this.fromMin,
    required this.toDay,
    required this.toMin,
    this.notify = false,
  }) : days = days ?? <int>[];

  DsKind kind;
  int start;
  int end;
  List<int> days;
  bool untilOn;

  /// «YYYY-MM-DD»
  String? until;
  DateTime fromDay;
  int fromMin;
  DateTime toDay;
  int toMin;
  bool notify;

  /// من الجدول الحاليّ، أو الافتراضيّ: يوميّاً ١٢ ليلاً ⇒ ٦ صباحاً، والمرّة من الساعة القادمة لساعتين.
  factory DsDraft.of(DsItem? it, int nowMs) {
    final next = ((nowMs + 60000) / 3600000).ceil() * 3600000;
    final d = DsDraft(
      fromDay: dsBagDay(next),
      fromMin: dsBagMinOf(next),
      toDay: dsBagDay(next + 2 * 3600000),
      toMin: dsBagMinOf(next + 2 * 3600000),
    );
    if (it == null) return d;
    d.kind = it.kind;
    if (it.kind == DsKind.once && it.fromMs != null && it.toMs != null) {
      d.fromDay = dsBagDay(it.fromMs!);
      d.fromMin = dsBagMinOf(it.fromMs!);
      d.toDay = dsBagDay(it.toMs!);
      d.toMin = dsBagMinOf(it.toMs!);
    } else {
      d.start = dsHmToMin(it.start) ?? d.start;
      d.end = dsHmToMin(it.end) ?? d.end;
      d.days = [...it.days];
      if (it.until != null) {
        d.untilOn = true;
        d.until = it.until;
      }
    }
    return d;
  }

  bool get crossesMidnight => kind != DsKind.once && end < start;

  int get fromMs => dsBagMs(fromDay, fromMin);
  int get toMs => dsBagMs(toDay, toMin);

  /// التحقّق قبل الحفظ (الخادم يتحقّق ثانيةً ويحكم) ⇒ الجدول المطبَّع، أو سببٌ عربيّ.
  ({DsSched? sched, String? why}) check(int nowMs) {
    if (kind == DsKind.once) {
      final f = fromMs, t = toMs;
      if (t <= f) return (sched: null, why: tl('النهاية يجب أن تكون بعد البداية'));
      if (t - f < kDsMinSpanMin * 60000) return (sched: null, why: tl('أقلّ مدّةٍ {0} دقيقة', [kDsMinSpanMin]));
      if (t - f > kDsMaxOnceDays * 86400000) return (sched: null, why: tl('أطول مدّةٍ للمرّة الواحدة 31 يوماً'));
      if (t <= nowMs + 60000) return (sched: null, why: tl('نهاية الإيقاف مضت — اختر وقتاً قادماً'));
      return (sched: DsSched(kind: DsKind.once, from: f, to: t), why: null);
    }
    if (start == end) return (sched: null, why: tl('ساعة البداية والنهاية متساويتان'));
    if ((end - start + 1440) % 1440 < kDsMinSpanMin) return (sched: null, why: tl('أقلّ مدّةٍ {0} دقيقة', [kDsMinSpanMin]));
    var k = kind;
    var ds = ({...days}.where((x) => x >= 0 && x <= 6).toList()..sort());
    if (k == DsKind.weekly) {
      if (ds.isEmpty) return (sched: null, why: tl('اختر يوماً واحداً على الأقلّ'));
      if (ds.length == 7) {
        k = DsKind.daily;
        ds = [];
      }
    } else {
      ds = [];
    }
    String? u;
    if (untilOn) {
      final s = dsYmdStart(until);
      if (s == null) return (sched: null, why: tl('اختر تاريخ النهاية'));
      if (s < (dsYmdStart(dsYmd(dsBagDay(nowMs))) ?? 0)) return (sched: null, why: tl('تاريخ النهاية مضى'));
      u = until;
    }
    return (sched: DsSched(kind: k, days: ds, start: start, end: end, until: u), why: null);
  }
}

/// المسودّة المقبولة ⇒ جسم PUT.
DsBody dsBodyOf(DsSched s, {required String username, String? name, String? phone, bool notify = false}) => s.kind == DsKind.once
    ? DsBody(username: username, name: name, phone: phone, kind: DsKind.once, fromMs: s.from, toMs: s.to, notify: notify)
    : DsBody(
        username: username,
        name: name,
        phone: phone,
        kind: s.kind,
        start: dsMinToHm(s.start ?? 0),
        end: dsMinToHm(s.end ?? 0),
        days: s.days,
        until: s.until,
        notify: notify,
      );

/* ───────────────────────── الحالة والنتائج ───────────────────────── */

/// نبرة سطر الحال: مقطوعٌ الآن · تعذّر · عاديّ · خافت.
enum DsTone { cut, bad, ok, muted }

DsTone dsTone(String state) => switch (state) {
      'disabled' => DsTone.cut,
      'disable_failing' || 'enable_failing' => DsTone.bad,
      'waiting' => DsTone.ok,
      _ => DsTone.muted,
    };

/// سطر زرّ صفحة المشترك: «معطّل حتى 6:00 ص» · «يُعطَّل 12/15 12:00ص» · …
String? dsMeta(DsItem? it) {
  if (it == null || !it.isLive) return null;
  String short(int ms) {
    final b = _bagOf(ms);
    final h12 = ((b.hour + 11) % 12) + 1;
    final hm = '$h12:${_pad(b.minute)}';
    return b.hour < 12 ? tl('{0}ص', [hm]) : tl('{0}م', [hm]);
  }

  switch (it.state) {
    case 'disabled':
      return it.windowToMs == null ? tl('معطّلٌ الآن') : tl('معطّل حتى {0}', [short(it.windowToMs!)]);
    case 'disable_failing':
    case 'enable_failing':
      return tl('تعذّر — يُعاد');
    case 'disabling':
    case 'enabling':
    case 'stopping':
      return tl('جارٍ…');
    case 'skipped':
      return tl('مُتخطّى هذه المرّة');
  }
  final n = it.nextFromMs;
  if (n == null) return null;
  final b = _bagOf(n);
  return tl('{0} {1}', ['${b.day}/${b.month}', short(n)]);
}

({String text, bool ok}) dsResumeText(String r) => switch (r) {
      'enabled' => (text: tl('شُغّل الآن — ويعود الجدول من الفترة القادمة'), ok: true),
      'released' => (text: tl('كان يعمل أصلاً — تُخطّيت هذه الفترة'), ok: true),
      'skipped' => (text: tl('تُخطّيت هذه الفترة — ويعود الجدول من الفترة القادمة'), ok: true),
      'held' => (text: tl('بقي معطّلاً: يمسكه «إيقاف المدينين» أو عُطّل يدويّاً — وتُخطّيت هذه الفترة'), ok: false),
      'busy' => (text: tl('عمليّةٌ أخرى على المشترك الآن — أعد المحاولة بعد لحظات'), ok: false),
      'gone' => (text: tl('المشترك لم يعد موجوداً عند الشركة'), ok: false),
      'enable_refused' => (text: tl('الشركة لا تقبل تشغيله الآن — نعيد المحاولة كلّ ربع ساعة، ويُشغَّل وحده حين تقبل'), ok: false),
      _ => (text: tl('تعذّر تشغيله الآن — نعيد المحاولة تلقائيّاً'), ok: false),
    };

({String text, bool ok}) dsStopText(String r) => switch (r) {
      'enabled' => (text: tl('أُوقف الجدول وشُغّل المشترك'), ok: true),
      'stopped' => (text: tl('أُوقف الجدول'), ok: true),
      'gone' => (text: tl('أُوقف الجدول — المشترك لم يعد موجوداً عند الشركة'), ok: true),
      'busy' => (text: tl('يُوقَف الجدول — عمليّةٌ أخرى على المشترك الآن، ويُشغَّل خلال دقيقة'), ok: false),
      'enable_refused' => (text: tl('أُوقف الجدول — الشركة لا تقبل تشغيله الآن، ونعيد المحاولة كلّ ربع ساعة'), ok: false),
      _ => (text: tl('أُوقف الجدول — تعذّر تشغيل المشترك الآن ونعيد المحاولة تلقائيّاً'), ok: false),
    };

/// حال الميزة للصفحة (لقائمة الأقسام وصفحة المشترك): null = لم يُعرف بعد. الموظّف بلا عرض المشتركين ولا تعطيلهم لا يسأل.
class DisableScheduleState {
  DisableScheduleState._();

  static final ValueNotifier<DsList?> gate = _DsGate();
  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static const ttl = Duration(minutes: 5);
  static const _cooldown = Duration(seconds: 30);

  static bool get on => gate.value?.usable ?? false;

  static bool get _mayAsk => !Perms.isEmployee || Perms.has(kDsPerm) || Perms.has('subscribers.view');

  /// من يُسأل له القسم (الموظّف بمفتاحه) — لقائمة العلامات ([DsMarksList]) كالبوّابة.
  static bool get mayAsk => _mayAsk;

  static Future<void> ensureFresh({bool force = false}) {
    if (!_mayAsk) return Future<void>.value();
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    if (!force) {
      final at = _fetchedAt;
      if (at != null && now.difference(at) < ttl) return Future<void>.value();
    }
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _fetch(epoch)).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _fetch(int epoch) async {
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (epoch != _epoch) return;
    if ((token == null || token.isEmpty) && CompanyRoute.currentKey == null) return;
    final l = await DisableScheduleApi.probe();
    if (epoch != _epoch) return;
    if (l == null) {
      _failedAt = DateTime.now();
      return;
    }
    _fetchedAt = DateTime.now();
    _failedAt = null;
    gate.value = DsList(available: l.available, supported: l.supported, reason: l.reason);
  }

  /// ما رأته الشاشة نفسها (أحدث) — بلا نداءٍ ثانٍ.
  static void seen(DsList l) {
    _fetchedAt = DateTime.now();
    _failedAt = null;
    gate.value = DsList(available: l.available, supported: l.supported, reason: l.reason);
  }

  /// حُفظ جدولٌ أو تغيّر ⇒ القراءة التالية طازجة (والقائمة الكاملة للعلامات معها).
  static void touched() {
    _fetchedAt = null;
    DsMarksList.touched();
  }

  static void reset() {
    _epoch++;
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    gate.value = null;
    DsMarksList.reset();
  }
}

/// قائمة «التعطيل المجدول» **كاملةً** لعلامات المشتركين بجانب الأسماء (٢١ ديسمبر — المالك: «بالرموز مال مؤقت والمجدولات… لازم تعممها»).
/// بوّابة القسم [DisableScheduleState] تسأل بلا صفوف (`?idx=-`) و[DisableScheduleState.seen] يُسقطها، فعلامة التعطيل المجدول لم تظهر
/// بالتطبيق قطّ (فحصها كان يضع الصفوف بيده). هنا القائمة نفسها للصفحة المفتوحة صراحةً — كـ`DcUpcomingMarks`: بمدّة البوّابة، وتعذّرٌ
/// يُعاد بعد ٣٠ ثانية. لا تُملأ من شاشة القسم ([DisableScheduleState.seen]): القسم قد يكون موجَّهاً لشركةٍ أخرى بـ«كل الشركات».
class DsMarksList {
  DsMarksList._();

  static final ValueNotifier<DsList?> current = ValueNotifier(null);
  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static const ttl = Duration(minutes: 5);
  static const _cooldown = Duration(seconds: 30);

  /// للاختبارات: المصدر بدل الخادم.
  @visibleForTesting
  static Future<DsResult<DsList>> Function()? debugFetch;

  static Future<void> ensureFresh({bool force = false}) {
    if (!DisableScheduleState.mayAsk) return Future<void>.value();
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    if (!force) {
      final at = _fetchedAt;
      if (at != null && now.difference(at) < ttl) return Future<void>.value();
    }
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _fetch(epoch)).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _fetch(int epoch) async {
    final fake = debugFetch;
    if (fake == null) {
      String? token;
      try {
        token = await AuthStorage.readToken();
      } catch (_) {
        token = null;
      }
      if (epoch != _epoch) return;
      if ((token == null || token.isEmpty) && CompanyRoute.currentKey == null) return;
    }
    final r = await (fake != null ? fake() : DisableScheduleApi.list());
    if (epoch != _epoch) return;
    if (!r.ok || r.data == null) {
      _failedAt = DateTime.now();
      return;
    }
    _fetchedAt = DateTime.now();
    _failedAt = null;
    current.value = r.data;
  }

  /// حُفظ جدولٌ أو تغيّر ⇒ القراءة التالية طازجة.
  static void touched() => _fetchedAt = null;

  static void reset() {
    _epoch++;
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    current.value = null;
  }
}

class _DsGate extends ValueNotifier<DsList?> {
  _DsGate() : super(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    scheduleMicrotask(DisableScheduleState.ensureFresh);
  }
}
