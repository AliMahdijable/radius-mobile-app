import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import '../services/permissions_service.dart';
import 'api_client.dart';
import 'auto_activate_api.dart' show AaResult;
import 'company_route.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التمديد التلقائي» (١٤ ديسمبر ٢٠٢٦ — server/autoExtend.js؛ المالك على صور نافذة التمديد: «تمام ابدي باقتراحك»): قاعدةٌ لكلّ مشترك —
/// كلّ ليلةٍ بساعتها (١١ مساءً افتراضاً) إن انتهى اشتراكه ولم يجدّد يُمدَّد ٢٤ ساعة بالنقاط، «حتى» مرّة/٣/٥ أو تاريخ. يتوقّف وحده إن جدّد
/// أو بلغ حدّه أو نفدت النقاط، ويصل الإشعار. الخادم يمدّد بمسار التمديد نفسه بجلسة الصفحة. الساس وايرث لنك.
///
/// عقد الخادم: GET /api/v2/auto-extend[?idx=] → {enabled, frozen?, supported, reason?, defaults:{hour, times, timesChoices, untilMaxDays}, tonight, rules:[…]}
///   PUT /api/v2/auto-extend/:idx {hour, times | until, profileId} → {rule} · POST /:idx/stop → {rule} · DELETE /:idx · GET /runs → {runs:[…]}
const String kAxPerm = 'subscribers.extend';
const List<int> kAxTimesChoices = [1, 3, 5];

class AxRule {
  const AxRule({
    required this.idx,
    this.username,
    this.name,
    required this.enabled,
    required this.hour,
    this.times,
    this.until,
    required this.done,
    this.profileId,
    this.nextAt,
    this.stopReason,
    this.lastStatus,
    this.lastMessage,
    this.lastRunAt,
  });

  final String idx;
  final String? username;
  final String? name;
  final bool enabled;

  /// ساعة بغداد (٠–٢٣).
  final int hour;

  /// «حتى»: عدد المرّات، أو null حين [until] ('YYYY-MM-DD').
  final int? times;
  final String? until;
  final int done;
  final String? profileId;
  final DateTime? nextAt;
  final String? stopReason;
  final String? lastStatus;
  final String? lastMessage;
  final DateTime? lastRunAt;

  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : ((username ?? '').trim().isNotEmpty ? username!.trim() : idx);

  static DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toUtc() : null;
  static String? _s(Object? v) => v == null ? null : ('$v'.trim().isEmpty ? null : '$v'.trim());
  static int? _i(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}');

  factory AxRule.fromJson(Map<String, dynamic> j) => AxRule(
        idx: '${j['idx'] ?? ''}',
        username: _s(j['username']),
        name: _s(j['name']),
        enabled: j['enabled'] == true,
        hour: (_i(j['hour']) ?? 23).clamp(0, 23),
        times: _i(j['times']),
        until: _s(j['until']),
        done: _i(j['done']) ?? 0,
        profileId: _s(j['profileId']),
        nextAt: _date(j['nextAt']),
        stopReason: _s(j['stopReason']),
        lastStatus: _s(j['lastStatus']),
        lastMessage: _s(j['lastMessage']),
        lastRunAt: _date(j['lastRunAt']),
      );
}

class AxList {
  const AxList({
    required this.enabled,
    this.frozen = false,
    required this.supported,
    this.reason,
    this.defaultHour = 23,
    this.defaultTimes = 3,
    this.timesChoices = kAxTimesChoices,
    this.untilMaxDays = 30,
    this.tonight = 0,
    this.rules = const [],
    this.routedWrites,
  });
  final bool enabled;
  final bool frozen;
  final bool supported;

  /// «كل الشركات» (١٧ ديسمبر — الخادم ax_routed): للطلب الموجَّه وحده — هل تُقبل كتابته الآن؛ null = عاديّ.
  final bool? routedWrites;
  final String? reason;
  final int defaultHour;
  final int defaultTimes;
  final List<int> timesChoices;
  final int untilMaxDays;
  final int tonight;
  final List<AxRule> rules;

  factory AxList.fromJson(Map<String, dynamic>? j) {
    final m = j ?? const <String, dynamic>{};
    final d = m['defaults'] is Map ? Map<String, dynamic>.from(m['defaults'] as Map) : const <String, dynamic>{};
    final raw = m['rules'];
    final tc = d['timesChoices'];
    int i(Object? v, int fb) => v is num ? v.round() : fb;
    return AxList(
      enabled: m['enabled'] == true,
      frozen: m['frozen'] == true,
      supported: m['supported'] != false,
      reason: m['reason'] is String ? m['reason'] as String : null,
      defaultHour: i(d['hour'], 23),
      defaultTimes: i(d['times'], 3),
      timesChoices: tc is List ? [for (final x in tc) if (x is num) x.round()] : kAxTimesChoices,
      untilMaxDays: i(d['untilMaxDays'], 30),
      tonight: i(m['tonight'], 0),
      rules: [if (raw is List) for (final r in raw) if (r is Map) AxRule.fromJson(Map<String, dynamic>.from(r))],
      routedWrites: m['routed_writes'] is bool ? m['routed_writes'] as bool : null,
    );
  }
}

class AutoExtendApi {
  AutoExtendApi._();
  static const _base = '/api/v2/auto-extend';

  static AaResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final b = e.response?.data;
      if (b is Map) {
        final msg = b['message'];
        return AaResult<T>(ok: false, code: b['code'] is String ? b['code'] as String : null, message: msg is String && msg.trim().isNotEmpty ? msg : fallback);
      }
    }
    if (kDebugMode) debugPrint('auto-extend: $e');
    return AaResult<T>(ok: false, message: fallback);
  }

  /// ردٌّ 4xx يصل ردّاً (validateStatus < 500) ⇒ فشلٌ برسالته لا نجاح.
  static AaResult<T>? _refused<T>(Map<String, dynamic>? b, String fallback) {
    if (b == null || b['success'] == true) return null;
    final msg = b['message'];
    return AaResult<T>(ok: false, code: b['code'] is String ? b['code'] as String : null, message: msg is String && msg.trim().isNotEmpty ? msg : fallback);
  }

  static Future<AaResult<AxList>> list({String? idx}) async {
    final fb = tl('تعذّرت قراءة التمديد التلقائي — أعد المحاولة');
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base, queryParameters: idx == null ? null : {'idx': idx});
      final no = _refused<AxList>(r.data, fb);
      if (no != null) return no;
      return AaResult(ok: true, data: AxList.fromJson(r.data));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<AaResult<AxRule>> save(String idx, {required int hour, int? times, String? until, String? profileId}) async {
    final fb = tl('تعذّر الحفظ — أعد المحاولة');
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}', data: {
        'hour': hour,
        if (until != null) 'until': until else 'times': times ?? 3,
        if (profileId != null) 'profileId': profileId,
      });
      final no = _refused<AxRule>(r.data, fb);
      if (no != null) return no;
      final rule = r.data?['rule'];
      if (rule is! Map) return AaResult(ok: false, message: fb);
      AutoExtendState.touched();
      return AaResult(ok: true, data: AxRule.fromJson(Map<String, dynamic>.from(rule)));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<AaResult<AxRule?>> stop(String idx) async {
    final fb = tl('تعذّر الإيقاف — أعد المحاولة');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}/stop');
      final no = _refused<AxRule?>(r.data, fb);
      if (no != null) return no;
      AutoExtendState.touched();
      final rule = r.data?['rule'];
      return AaResult(ok: true, data: rule is Map ? AxRule.fromJson(Map<String, dynamic>.from(rule)) : null);
    } catch (e) {
      return _fail(e, fb);
    }
  }
}

// ── النصوص (أرقامٌ لا أسماء أشهر؛ الساعة «11:00 مساءً») ──
String axHourLabel(int h) {
  final h12 = ((h + 11) % 12) + 1;
  return h < 12 ? tl('{0}:00 صباحاً', [h12]) : tl('{0}:00 مساءً', [h12]);
}

String axTimesLabel(int n) => switch (n) { 1 => tl('مرّة'), 2 => tl('مرّتين'), _ => tl('{0} مرّات', [n]) };

/// «الليلة 11:00 مساءً» · «غداً 11:00 مساءً» · «2026/12/20 11:00 مساءً» بتوقيت بغداد.
String axNextLabel(DateTime? t, {DateTime? now}) {
  if (t == null) return '';
  int day(DateTime x) => (x.toUtc().millisecondsSinceEpoch + 3 * 3600000) ~/ 86400000;
  final b = t.toUtc().add(const Duration(hours: 3));
  final d = day(t) - day(now ?? DateTime.now());
  final h = axHourLabel(b.hour);
  if (d <= 0) return tl('الليلة {0}', [h]);
  if (d == 1) return tl('غداً {0}', [h]);
  return '${b.year}/${b.month.toString().padLeft(2, '0')}/${b.day.toString().padLeft(2, '0')} $h';
}

/// سطر الحال بالقائمة وبالنافذة: النصّ ونبرته (ok = يعمل).
({String text, bool ok}) axHeadline(AxRule r) {
  final count = r.times != null ? tl('مُدّد {0} من {1}', [r.done, r.times!]) : tl('مُدّد {0}', [r.done]);
  if (r.enabled && r.nextAt != null) return (text: '$count · ${tl('التالي {0}', [axNextLabel(r.nextAt)])}', ok: true);
  return (text: switch (r.stopReason) {
    'renewed' => tl('توقّف — جدّد اشتراكه'),
    'done' => tl('انتهت التمديدات ({0})', [count]),
    'no_points' => tl('توقّف — نفدت النقاط'),
    'no_method' => tl('توقّف — لا تمديد بالنقاط لهذا المشترك'),
    'unknown' => tl('توقّف — التمديد غير مؤكَّد، افحص المشترك'),
    'failed' => r.lastMessage ?? tl('توقّف — لم يتمّ التمديد'),
    'gone' => tl('توقّف — المشترك غير موجود'),
    'manual' => tl('أوقفته'),
    _ => r.lastMessage ?? tl('متوقّف'),
  }, ok: false);
}

/// حال الميزة للصفحة: null = لم يُعرف بعد. الموظّف بلا [kAxPerm] لا يسأل.
class AutoExtendState {
  AutoExtendState._();

  static final ValueNotifier<AxList?> gate = _AxGate();
  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static const ttl = Duration(minutes: 5);
  static const _cooldown = Duration(seconds: 30);

  static bool get on {
    final v = gate.value;
    return v != null && v.enabled && v.supported;
  }

  static Future<void> ensureFresh({bool force = false}) {
    if (Perms.isEmployee && !Perms.has(kAxPerm)) return Future<void>.value();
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
    final r = await AutoExtendApi.list();
    if (epoch != _epoch) return;
    if (!r.ok || r.data == null) {
      _failedAt = DateTime.now();
      return;
    }
    _fetchedAt = DateTime.now();
    _failedAt = null;
    gate.value = r.data;
  }

  static void seen(AxList l) {
    _fetchedAt = DateTime.now();
    _failedAt = null;
    gate.value = l;
  }

  static void touched() => _fetchedAt = null;

  static void reset() {
    _epoch++;
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    gate.value = null;
  }
}

/// الاستماع يطلب حاله (كبوّابة «التفعيل التلقائي»).
class _AxGate extends ValueNotifier<AxList?> {
  _AxGate() : super(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    scheduleMicrotask(AutoExtendState.ensureFresh);
  }
}
