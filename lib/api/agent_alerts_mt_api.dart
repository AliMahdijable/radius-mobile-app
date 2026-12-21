import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';

/// «الإنذار الفوريّ من المايكروتك» (١٢ ديسمبر — الخادم server/agentAlertsMt.js): راوتر الوكيل يفحص أجهزته بنفسه كلّ ١٠ ثوانٍ
/// (Netwatch) ويبلغ الخادم فوراً، ونبضةٌ كلّ دقيقة — فيصل «انقطع» خلال نصف دقيقة والتطبيق مغلق. الخادم يعطي الخطّة (المداخل
/// والسكربت والمجدول) برمزٍ للصفحة، والتطبيق ينفّذها على الراوتر ([MtWatchInstaller]).

/// الراوتر المثبَّت عليه.
class MtRouterState {
  const MtRouterState({
    required this.routerId,
    this.name,
    required this.state,
    this.installedMs,
    this.lastHbMs,
    this.fresh = false,
    this.silentSinceMs,
    this.version,
    this.uptimeS,
    this.entries = 0,
    this.missing = 0,
    this.extra = 0,
  });
  final int routerId;
  final String? name;

  /// pending (لم ينبض بعد) · active
  final String state;
  final int? installedMs;
  final int? lastHbMs;

  /// نبض خلال ٩٠ث
  final bool fresh;

  /// قيل «لا يتّصل» عن صمتٍ بدأ منذ
  final int? silentSinceMs;
  final String? version;
  final int? uptimeS;

  /// الأجهزة التي يفحصها
  final int entries;

  /// أجهزةٌ أُضيفت بعد التثبيت ولا يفحصها — «تحديث» يضيفها
  final int missing;

  /// أجهزةٌ حُذفت وما زال يفحصها
  final int extra;

  bool get pending => lastHbMs == null;
  bool get silent => silentSinceMs != null;

  static MtRouterState? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['router_id'] as num?)?.toInt();
    if (id == null) return null;
    return MtRouterState(
      routerId: id,
      name: j['name']?.toString(),
      state: '${j['state'] ?? 'pending'}',
      installedMs: (j['installed_ms'] as num?)?.toInt(),
      lastHbMs: (j['last_hb_ms'] as num?)?.toInt(),
      fresh: j['fresh'] == true,
      silentSinceMs: (j['silent_since_ms'] as num?)?.toInt(),
      version: j['version']?.toString(),
      uptimeS: (j['uptime_s'] as num?)?.toInt(),
      entries: (j['entries'] as num?)?.toInt() ?? 0,
      missing: (j['missing'] as num?)?.toInt() ?? 0,
      extra: (j['extra'] as num?)?.toInt() ?? 0,
    );
  }
}

/// مايكروتك من أجهزة الصفحة يصلح للتثبيت عليه.
class MtCandidate {
  const MtCandidate({required this.id, required this.name, required this.ip, this.type, this.protocol, this.apiPort, this.hasCreds = false});
  final int id;
  final String name;
  final String ip;
  final String? type;
  final String? protocol;
  final int? apiPort;
  final bool hasCreds;

  static MtCandidate? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    if (id == null) return null;
    return MtCandidate(
      id: id,
      name: '${j['name'] ?? '#$id'}',
      ip: '${j['ip'] ?? ''}',
      type: j['type']?.toString(),
      protocol: j['protocol']?.toString(),
      apiPort: (j['api_port'] as num?)?.toInt(),
      hasCreds: j['has_creds'] == true,
    );
  }
}

class MtStatus {
  const MtStatus({required this.available, this.canUse = false, this.canEdit = false, this.router, this.candidates = const [], this.minVersion});
  final bool available;
  final bool canUse;
  final bool canEdit;
  final MtRouterState? router;
  final List<MtCandidate> candidates;
  final String? minVersion;

  static const off = MtStatus(available: false);

  factory MtStatus.fromJson(Map<String, dynamic> j) {
    final c = j['candidates'];
    return MtStatus(
      available: j['available'] == true,
      canUse: j['can_use'] == true,
      canEdit: j['can_edit'] == true,
      router: MtRouterState.fromJson(j['router']),
      candidates: c is List ? c.map(MtCandidate.fromJson).whereType<MtCandidate>().toList() : const [],
      minVersion: j['min_version']?.toString(),
    );
  }

  /// المرشّح المقترح: الراوتر المثبَّت عليه، وإلّا أوّل «راوتر» بيوزرٍ محفوظ، وإلّا أوّل ما له يوزر.
  MtCandidate? get suggested {
    final r = router;
    if (r != null) {
      for (final c in candidates) {
        if (c.id == r.routerId) return c;
      }
    }
    for (final c in candidates) {
      if (c.hasCreds && c.type == 'router') return c;
    }
    for (final c in candidates) {
      if (c.hasCreds) return c;
    }
    return null;
  }
}

/// الخطّة كما يعطيها الخادم (تُنفَّذ كما هي — لا يُبنى سكربتٌ بالتطبيق).
class MtPlan {
  const MtPlan(
      {required this.pageKey, required this.major, required this.netwatchPrefix, required this.scriptName, required this.schedulerName,
      required this.netwatch, required this.script, required this.scheduler});
  final String pageKey;
  final int major;
  final String netwatchPrefix;
  final String scriptName;
  final String schedulerName;
  final List<Map<String, String>> netwatch;
  final Map<String, String> script;
  final Map<String, String> scheduler;

  static Map<String, String> _strMap(Object? m) =>
      m is Map ? {for (final e in m.entries) '${e.key}': '${e.value}'} : const {};

  static MtPlan? fromJson(Object? j) {
    if (j is! Map) return null;
    final rm = j['remove'];
    final nw = j['netwatch'];
    if (rm is! Map || nw is! List) return null;
    final prefix = '${rm['netwatch_prefix'] ?? ''}';
    // بادئةٌ بشكلها وحده: الحذف بها لا يمسّ مداخل الوكيل الأخرى
    if (!RegExp(r'^mysvcs:[0-9a-f]{6}:$').hasMatch(prefix)) return null;
    final entries = nw.map(_strMap).where((m) => m.isNotEmpty && (m['comment'] ?? '').startsWith(prefix)).toList();
    if (entries.length != nw.length) return null;
    return MtPlan(
      pageKey: '${j['page_key'] ?? ''}',
      major: (j['major'] as num?)?.toInt() ?? 0,
      netwatchPrefix: prefix,
      scriptName: '${rm['script'] ?? ''}',
      schedulerName: '${rm['scheduler'] ?? ''}',
      netwatch: entries,
      script: _strMap(j['script']),
      scheduler: _strMap(j['scheduler']),
    );
  }

  /// للإطفاء: ما يُحذف وحده (بلا مداخل)
  static MtPlan? removeOnly(Object? rm) {
    if (rm is! Map) return null;
    final prefix = '${rm['netwatch_prefix'] ?? ''}';
    if (!RegExp(r'^mysvcs:[0-9a-f]{6}:$').hasMatch(prefix)) return null;
    return MtPlan(
        pageKey: prefix.substring(7, 13),
        major: 0,
        netwatchPrefix: prefix,
        scriptName: '${rm['script'] ?? ''}',
        schedulerName: '${rm['scheduler'] ?? ''}',
        netwatch: const [],
        script: const {},
        scheduler: const {});
  }
}

class MtSetup {
  const MtSetup({required this.token, required this.plan, this.devices = 0, this.skipped = 0});
  final String token;
  final MtPlan plan;
  final int devices;
  final int skipped;
}

class AgentAlertsMtApi {
  AgentAlertsMtApi._();

  static String? _msg(Object? data) => data is Map && data['message'] != null ? '${data['message']}' : null;

  /// شركة الراوتر بـ«كل الشركات» (٢١ ديسمبر — companyRoutingAllow agent-alerts-mt-*): مفتاحٌ ⇒ موجَّهٌ لها صراحةً؛ null ⇒ كما كان حرفاً.
  static Options? _via(String? companyKey) => companyKey == null ? null : CompanyRoute.explicit(companyKey);

  /// null = تعذّر؛ [MtStatus.off] = غير مفتوحٍ لحسابك.
  static Future<MtStatus?> status({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/agent-alerts/mt/status', options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return MtStatus.fromJson(Map<String, dynamic>.from(d));
      if (r.statusCode == 403 || r.statusCode == 404) return MtStatus.off;
    } on DioException catch (e) {
      final c = e.response?.statusCode;
      if (c == 403 || c == 404) return MtStatus.off;
      if (kDebugMode) debugPrint('⚠️ agent-alerts-mt status: ${e.message}');
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ agent-alerts-mt status: $e');
    }
    return null;
  }

  static Future<({MtSetup? setup, String? message})> setup({required int routerId, required String ros, String? companyKey}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/agent-alerts/mt/setup',
          data: {'router_id': routerId, 'ros': ros}, options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) {
        final plan = MtPlan.fromJson(d['plan']);
        final token = '${d['token'] ?? ''}';
        if (plan == null || !RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(token)) return (setup: null, message: 'ردٌّ غير مفهوم من الخادم');
        return (
          setup: MtSetup(token: token, plan: plan, devices: (d['devices'] as num?)?.toInt() ?? 0, skipped: (d['skipped'] as num?)?.toInt() ?? 0),
          message: null
        );
      }
      return (setup: null, message: _msg(r.data) ?? 'تعذّر الآن — حاول بعد قليل');
    } on DioException catch (e) {
      return (setup: null, message: _msg(e.response?.data) ?? 'تعذّر الاتّصال بالخادم');
    } catch (_) {
      return (setup: null, message: 'تعذّر الاتّصال بالخادم');
    }
  }

  static Future<bool> installed({required String token, required String ros, String? companyKey}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/agent-alerts/mt/installed',
          data: {'token': token, 'ros': ros}, options: _via(companyKey));
      return r.data?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// الإطفاء عندنا (يُبطل الرمز) ⇒ ما يُحذف من الراوتر.
  static Future<({MtPlan? remove, String? message})> off({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('/api/v2/agent-alerts/mt', options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return (remove: MtPlan.removeOnly(d['remove']), message: null);
      return (remove: null, message: _msg(r.data) ?? 'تعذّر الآن — حاول بعد قليل');
    } on DioException catch (e) {
      return (remove: null, message: _msg(e.response?.data) ?? 'تعذّر الاتّصال بالخادم');
    } catch (_) {
      return (remove: null, message: 'تعذّر الاتّصال بالخادم');
    }
  }
}
