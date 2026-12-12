import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/format.dart' show arCount, arMinutes;
import 'api_client.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تحديث الاتصال المجدول» (١٢ ديسمبر ٢٠٢٦ — الخادم server/connRefresh.js؛ المالك: «مقترح اضافة جدول اطفاء مشترك جهاز النانو مالته…»
/// ثمّ «مو كل النانوات تدعم ولا كل اجهزه الضوئي تدعم فعلى الاغلب نسوي شي من يمنا افضل»).
/// من جهتنا لا من جهاز المشترك: يفصل جلسته من الشركة بالوقت الذي تختاره ثمّ يتأكّد أنّه رجع بجلسةٍ جديدة؛ إن كان يحمّل وقتها يؤجَّل نصف
/// ساعة (حتى ثلاث مرّات). «جرّب الآن» يجري الخطوات فوراً. الساس وحده الآن؛ صلاحيّة زرّ «فصل» نفسها.

const String kCrPerm = 'subscribers.toggle';
const List<int> kCrEveryChoices = [1, 2, 3, 7];
const String kCrDefaultTime = '05:00';

/// «12 ثانية» · «ثانيتين» · «5 ثوانٍ».
String crSeconds(int n) => arCount(n, one: tl('ثانية'), two: tl('ثانيتين'), few: tl('ثوانٍ'), many: tl('ثانية'));

/// زمن الرجوع: بالثواني حتى ٩٠ث، ثمّ بالدقائق.
String crBackText(int s) => s < 90 ? crSeconds(s < 1 ? 1 : s) : arMinutes((s / 60).round());

/// «يومياً» · «كلّ يومين» · «كلّ 3 أيام» · «أسبوعيّاً».
String crEveryLabel(int d) => switch (d) {
      1 => tl('يومياً'),
      7 => tl('أسبوعيّاً'),
      2 => tl('كلّ يومين'),
      _ => tl('كلّ {0}', [arCount(d, one: tl('يوم'), two: tl('يومين'), few: tl('أيام'), many: tl('يوماً'))]),
    };

/// «05:00» ⇒ «5:00 صباحاً» / «17:30» ⇒ «5:30 مساءً».
String crTimeLabel(String hhmm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm);
  if (m == null) return hhmm;
  final h = int.parse(m.group(1)!);
  final mm = m.group(2)!;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return h < 12 ? tl('{0}:{1} صباحاً', [h12, mm]) : tl('{0}:{1} مساءً', [h12, mm]);
}

/// نصّ النتيجة (يُترجم بالتطبيق — الخادم يرسل رمزها والأرقام).
String crOutcomeText(String? outcome, {int? backS, String? detail}) => switch (outcome) {
      'done' => backS == null ? tl('تمّ — رجع متّصلاً') : tl('تمّ — رجع متّصلاً خلال {0}', [crBackText(backS)]),
      'not_back' => tl('فُصلت جلسته ولم يرجع متّصلاً خلال ستّ دقائق — افحص جهازه'),
      'not_dropped' => tl('أُرسل أمر الفصل ولم تسقط الجلسة — ما زال متّصلاً بجلسته نفسها'),
      'not_online' => tl('غير متّصلٍ وقت التنفيذ — لا حاجة للتحديث'),
      'postponed' => tl('كان يحمّل وقت الموعد — أُجّل نصف ساعة'),
      'busy_skipped' => tl('بقي يحمّل ساعةً ونصفاً — أُجّل للموعد القادم'),
      'failed' => (detail ?? '').trim().isEmpty ? tl('الشركة لم تفصل الجلسة') : tl('الشركة لم تفصل الجلسة: {0}', [detail!.trim()]),
      'no_session' => tl('لا جلسة محفوظة لهذه الصفحة بالخادم — افتح التطبيق مرّة'),
      'sas_down' => tl('الشركة لم تردّ'),
      'gone' => tl('المشترك غير موجودٍ عند الشركة — أُوقف جدوله'),
      'interrupted' => tl('انقطع التنفيذ بإعادة تشغيل الخادم'),
      'missed' => tl('فات موعده'),
      'paused' => tl('موقوف — الصفحة لم تُستعمل منذ مدّة'),
      'running' => tl('جارٍ…'),
      _ => tl('لم يتمّ'),
    };

/// النتائج الطيّبة (أخضر) والمحايدة (رماديّ) — وغيرها تحذير.
bool crOutcomeGood(String? o) => o == 'done';
bool crOutcomeNeutral(String? o) => o == 'not_online' || o == 'postponed' || o == 'running' || o == 'missed' || o == 'paused';

DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
int? _int(Object? v) => v is num ? v.round() : (v is String ? int.tryParse(v) : null);

class CrRule {
  const CrRule({
    required this.idx,
    this.name,
    required this.time,
    required this.everyDays,
    required this.enabled,
    this.nextAt,
    this.postponed = 0,
    this.running = false,
    this.lastAt,
    this.lastOutcome,
    this.lastBackS,
  });

  final String idx;
  final String? name;
  final String time;
  final int everyDays;
  final bool enabled;
  final DateTime? nextAt;
  final int postponed;
  final bool running;
  final DateTime? lastAt;
  final String? lastOutcome;
  final int? lastBackS;

  factory CrRule.fromJson(Map<String, dynamic> j) => CrRule(
        idx: '${j['idx'] ?? ''}',
        name: j['name'] is String ? j['name'] as String : null,
        time: j['time'] is String ? j['time'] as String : kCrDefaultTime,
        everyDays: (_int(j['every_days']) ?? 1).clamp(1, 30),
        enabled: j['enabled'] == true,
        nextAt: _date(j['next_at']),
        postponed: _int(j['postponed']) ?? 0,
        running: j['running'] == true,
        lastAt: _date(j['last_at']),
        lastOutcome: j['last_outcome'] is String ? j['last_outcome'] as String : null,
        lastBackS: _int(j['last_back_s']),
      );
}

class CrRun {
  const CrRun({required this.id, required this.kind, this.startedAt, this.endedAt, required this.outcome, this.backS, this.detail, this.by});
  final String id;
  final String kind;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final String outcome;
  final int? backS;
  final String? detail;
  final String? by;

  bool get done => outcome != 'running';
  String get text => crOutcomeText(outcome, backS: backS, detail: detail);

  factory CrRun.fromJson(Map<String, dynamic> j) => CrRun(
        id: '${j['id'] ?? ''}',
        kind: j['kind'] == 'manual' ? 'manual' : 'scheduled',
        startedAt: _date(j['started_at']),
        endedAt: _date(j['ended_at']),
        outcome: j['outcome'] is String ? j['outcome'] as String : 'running',
        backS: _int(j['back_s']),
        detail: j['detail'] is String ? j['detail'] as String : null,
        by: j['by'] is String ? j['by'] as String : null,
      );
}

/// حال الميزة للصفحة + قاعدة هذا المشترك وآخر تنفيذاته.
class CrState {
  const CrState({
    required this.enabled,
    this.frozen = false,
    required this.supported,
    this.reason,
    this.everyMax = 30,
    this.rule,
    this.runs = const [],
    this.running = false,
  });
  final bool enabled;
  final bool frozen;
  final bool supported;
  final String? reason;
  final int everyMax;
  final CrRule? rule;
  final List<CrRun> runs;
  final bool running;

  bool get usable => enabled && supported;

  factory CrState.fromJson(Map<String, dynamic>? j, String idx) {
    final m = j ?? const <String, dynamic>{};
    final rules = m['rules'];
    final runs = m['runs'];
    CrRule? rule;
    if (rules is List) {
      for (final r in rules) {
        if (r is Map && '${r['idx']}' == idx) rule = CrRule.fromJson(Map<String, dynamic>.from(r));
      }
    }
    return CrState(
      enabled: m['enabled'] == true,
      frozen: m['frozen'] == true,
      supported: m['supported'] != false,
      reason: m['reason'] is String ? m['reason'] as String : null,
      everyMax: _int(m['every_max']) ?? 30,
      rule: rule,
      runs: [if (runs is List) for (final r in runs) if (r is Map) CrRun.fromJson(Map<String, dynamic>.from(r))],
      running: m['running'] == true,
    );
  }
}

class CrResult<T> {
  const CrResult({required this.ok, this.data, this.code, this.message});
  final bool ok;
  final T? data;
  final String? code;
  final String? message;
}

class ConnRefreshApi {
  ConnRefreshApi._();
  static const _base = '/api/v2/conn-refresh';

  /// ردٌّ بـ4xx يصل ردّاً لا استثناءً (validateStatus < 500) ⇒ نقرأ success/code/message منه.
  static CrResult<T>? _refused<T>(Response<Map<String, dynamic>> r, String fallback) {
    final b = r.data;
    if ((r.statusCode ?? 0) < 400 && b != null && b['success'] != false) return null;
    final msg = b?['message'];
    return CrResult<T>(
      ok: false,
      code: b?['code'] is String ? b!['code'] as String : null,
      message: msg is String && msg.trim().isNotEmpty ? msg : fallback,
    );
  }

  static CrResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final b = e.response?.data;
      if (b is Map) {
        final msg = b['message'];
        return CrResult<T>(ok: false, code: b['code'] is String ? b['code'] as String : null, message: msg is String && msg.trim().isNotEmpty ? msg : fallback);
      }
    }
    if (kDebugMode) debugPrint('conn-refresh: $e');
    return CrResult<T>(ok: false, message: fallback);
  }

  static Future<CrResult<CrState>> load(String idx) async {
    final fb = tl('تعذّرت قراءة تحديث الاتصال — أعد المحاولة');
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base, queryParameters: {'idx': idx});
      final no = _refused<CrState>(r, fb);
      if (no != null) return no;
      return CrResult(ok: true, data: CrState.fromJson(r.data, idx));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<CrResult<CrRule>> save(String idx, {required String time, required int everyDays, bool enabled = true}) async {
    final fb = tl('تعذّر الحفظ — أعد المحاولة');
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}',
          data: {'time': time, 'every_days': everyDays, 'enabled': enabled});
      final no = _refused<CrRule>(r, fb);
      if (no != null) return no;
      final rule = r.data?['rule'];
      if (rule is! Map) return CrResult(ok: false, message: fb);
      return CrResult(ok: true, data: CrRule.fromJson(Map<String, dynamic>.from(rule)));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<CrResult<bool>> remove(String idx) async {
    final fb = tl('تعذّر — أعد المحاولة');
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}');
      final no = _refused<bool>(r, fb);
      if (no != null) return no;
      return const CrResult(ok: true, data: true);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// هل الميزة مفتوحة للصفحة — لمن يرى المشتركين (الموظّف بلا صلاحيّة «فصل» يرى الزرّ مقفلاً بمكانه). null = تعذّر.
  static Future<bool?> featureOn() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/status');
      if ((r.statusCode ?? 0) >= 400) return null;
      return r.data?['enabled'] == true;
    } catch (_) {
      return null;
    }
  }

  /// «جرّب الآن» ⇒ رقم التنفيذ (النتيجة من [run]).
  static Future<CrResult<String>> runNow(String idx) async {
    final fb = tl('تعذّر التنفيذ الآن — أعد المحاولة');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}/run', data: const <String, dynamic>{});
      final no = _refused<String>(r, fb);
      if (no != null) return no;
      final id = r.data?['run_id'];
      if (id == null || '$id'.isEmpty) return CrResult(ok: false, message: fb);
      return CrResult(ok: true, data: '$id');
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<CrResult<CrRun>> run(String id) async {
    final fb = tl('تعذّرت قراءة النتيجة');
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/runs/${Uri.encodeComponent(id)}');
      final no = _refused<CrRun>(r, fb);
      if (no != null) return no;
      final run = r.data?['run'];
      if (run is! Map) return CrResult(ok: false, message: fb);
      return CrResult(ok: true, data: CrRun.fromJson(Map<String, dynamic>.from(run)));
    } catch (e) {
      return _fail(e, fb);
    }
  }
}
