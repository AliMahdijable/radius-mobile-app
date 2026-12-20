import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// «حركة المرور» من السيرفر الرئيسيّ (٢١ ديسمبر — الخادم server/mainTraffic.js). المالك: «ضيف ميزه جديده تطلب من الوكيل اضافة
/// السيرفر الرئيسي حتى نضيف مرور الترفك بالبرج» ثمّ «اي ابدي بحركة المرور ودخلها بنسخة 221».
///
/// الوكيل يختار مايكروتك من «الأجهزة» ومنفذ خطّ المزوّد. «يرسلها السيرفر» (push): الخادم يعطي خطّة سكربتٍ ومجدول والتطبيق ينفّذها على
/// الراوتر ([MainTrafficInstaller]) فيرسل عدّادَي المنفذ كلّ دقيقة والتطبيق مغلق. «من التطبيق» (app): التطبيق وهو مفتوح يقرأ ويرسل.
/// تحميل = ما يستلمه منفذ الخطّ · رفع = ما يرسله.

/// قيمةٌ قصوى أو دنيا بوقتها.
class MtExtreme {
  const MtExtreme({required this.bps, required this.atMs});
  final int bps;
  final int atMs;

  static MtExtreme? fromJson(Object? j) {
    if (j is! Map) return null;
    final b = (j['bps'] as num?)?.toInt();
    final a = (j['at_ms'] as num?)?.toInt();
    return b == null || a == null ? null : MtExtreme(bps: b, atMs: a);
  }
}

/// نقطة الرسمة (خمس دقائق).
class MtPoint {
  const MtPoint({required this.tMs, required this.rx, required this.tx});
  final int tMs;
  final int rx;
  final int tx;
}

/// اليوم بتوقيت بغداد.
class MtToday {
  const MtToday({
    required this.fromMs,
    this.samples = 0,
    this.coverage = 0,
    this.series = const [],
    this.max,
    this.min,
    this.avgBps,
    this.rxBytes = 0,
    this.txBytes = 0,
  });
  final int fromMs;
  final int samples;

  /// نسبة دقائق اليوم المقروءة (٠–١)
  final double coverage;
  final List<MtPoint> series;
  final MtExtreme? max;
  final MtExtreme? min;
  final int? avgBps;
  final int rxBytes;
  final int txBytes;

  bool get empty => samples == 0;

  static MtToday? fromJson(Object? j) {
    if (j is! Map) return null;
    final s = j['series'];
    return MtToday(
      fromMs: (j['from_ms'] as num?)?.toInt() ?? 0,
      samples: (j['samples'] as num?)?.toInt() ?? 0,
      coverage: (j['coverage'] as num?)?.toDouble() ?? 0,
      series: s is List
          ? [
              for (final p in s)
                if (p is Map && p['t_ms'] is num)
                  MtPoint(tMs: (p['t_ms'] as num).toInt(), rx: (p['rx_bps'] as num?)?.toInt() ?? 0, tx: (p['tx_bps'] as num?)?.toInt() ?? 0),
            ]
          : const [],
      max: MtExtreme.fromJson(j['max']),
      min: MtExtreme.fromJson(j['min']),
      avgBps: (j['avg_bps'] as num?)?.toInt(),
      rxBytes: (j['rx_bytes'] as num?)?.toInt() ?? 0,
      txBytes: (j['tx_bytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// السيرفر الرئيسيّ المضاف.
class MtConfig {
  const MtConfig({
    required this.deviceId,
    this.deviceName,
    this.deviceModel,
    this.deviceMissing = false,
    required this.iface,
    required this.method,
    required this.state,
    this.installedMs,
    this.firstMs,
    this.rxBps,
    this.txBps,
    this.lastMs,
    this.fresh = false,
    this.pushMs,
    this.noIface = false,
    this.version,
    this.today,
  });
  final int deviceId;
  final String? deviceName;
  final String? deviceModel;

  /// حُذف الجهاز من «الأجهزة» بعد إضافته
  final bool deviceMissing;
  final String iface;

  /// push · app
  final String method;

  /// pending (لم تصل قراءة) · active
  final String state;
  final int? installedMs;
  final int? firstMs;
  final int? rxBps;
  final int? txBps;
  final int? lastMs;

  /// قراءةٌ خلال ٣ دقائق
  final bool fresh;

  /// آخر بلاغٍ من الراوتر (ولو بلا عيّنة)
  final int? pushMs;

  /// الراوتر يقول: المنفذ لم يعد موجوداً
  final bool noIface;
  final String? version;
  final MtToday? today;

  bool get push => method != 'app';
  bool get hasReading => lastMs != null;

  static MtConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['device_id'] as num?)?.toInt();
    if (id == null) return null;
    final last = j['last'];
    return MtConfig(
      deviceId: id,
      deviceName: j['device_name']?.toString(),
      deviceModel: j['device_model']?.toString(),
      deviceMissing: j['device_missing'] == true,
      iface: '${j['iface'] ?? ''}',
      method: '${j['method'] ?? 'push'}',
      state: '${j['state'] ?? 'pending'}',
      installedMs: (j['installed_ms'] as num?)?.toInt(),
      firstMs: (j['first_ms'] as num?)?.toInt(),
      rxBps: last is Map ? (last['rx_bps'] as num?)?.toInt() : null,
      txBps: last is Map ? (last['tx_bps'] as num?)?.toInt() : null,
      lastMs: last is Map ? (last['at_ms'] as num?)?.toInt() : null,
      fresh: j['fresh'] == true,
      pushMs: (j['push_ms'] as num?)?.toInt(),
      noIface: j['no_iface'] == true,
      version: j['version']?.toString(),
      today: MtToday.fromJson(j['today']),
    );
  }
}

/// مايكروتك من أجهزة الصفحة يصلح سيرفراً رئيسيّاً.
class MtServerCandidate {
  const MtServerCandidate(
      {required this.id, required this.name, required this.ip, this.type, this.model, this.protocol, this.apiPort, this.hasCreds = false});
  final int id;
  final String name;
  final String ip;
  final String? type;
  final String? model;
  final String? protocol;
  final int? apiPort;
  final bool hasCreds;

  static MtServerCandidate? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    if (id == null) return null;
    return MtServerCandidate(
      id: id,
      name: '${j['name'] ?? '#$id'}',
      ip: '${j['ip'] ?? ''}',
      type: j['type']?.toString(),
      model: j['model']?.toString(),
      protocol: j['protocol']?.toString(),
      apiPort: (j['api_port'] as num?)?.toInt(),
      hasCreds: j['has_creds'] == true,
    );
  }
}

class MainTrafficStatus {
  const MainTrafficStatus({required this.available, this.canEdit = false, this.config, this.candidates = const [], this.minVersion});
  final bool available;
  final bool canEdit;
  final MtConfig? config;
  final List<MtServerCandidate> candidates;
  final String? minVersion;

  static const off = MainTrafficStatus(available: false);

  factory MainTrafficStatus.fromJson(Map<String, dynamic> j) {
    final c = j['candidates'];
    return MainTrafficStatus(
      available: j['available'] == true,
      canEdit: j['can_edit'] == true,
      config: MtConfig.fromJson(j['config']),
      candidates: c is List ? c.map(MtServerCandidate.fromJson).whereType<MtServerCandidate>().toList() : const [],
      minVersion: j['min_version']?.toString(),
    );
  }

  /// المقترح: المضاف، وإلّا مايكروتكٌ باعتماداتٍ اسمه أو موديله يدلّ على سيرفر (CCR · سيرفر · رئيس · server · main · core)،
  /// وإلّا أوّل «راوتر» باعتمادات، وإلّا أوّل ما له اعتمادات.
  MtServerCandidate? get suggested {
    final cfg = config;
    if (cfg != null) {
      for (final c in candidates) {
        if (c.id == cfg.deviceId) return c;
      }
    }
    final mainLike = RegExp(r'(سيرفر|رئيس|server|main|core|^ccr)', caseSensitive: false);
    for (final c in candidates) {
      if (c.hasCreds && (mainLike.hasMatch(c.name) || mainLike.hasMatch(c.model ?? ''))) return c;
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
class MtTrafficPlan {
  const MtTrafficPlan({required this.scriptName, required this.schedulerName, required this.script, required this.scheduler});
  final String scriptName;
  final String schedulerName;
  final Map<String, String> script;
  final Map<String, String> scheduler;

  static final nameRe = RegExp(r'^mysvcs-tr-[0-9a-f]{6}$');
  static Map<String, String> _strMap(Object? m) => m is Map ? {for (final e in m.entries) '${e.key}': '${e.value}'} : const {};

  static MtTrafficPlan? fromJson(Object? j) {
    if (j is! Map) return null;
    final rm = j['remove'];
    if (rm is! Map) return null;
    final sn = '${rm['script'] ?? ''}';
    final hn = '${rm['scheduler'] ?? ''}';
    // اسمٌ بشكله وحده: الحذف به لا يمسّ سكربتات الوكيل الأخرى
    if (!nameRe.hasMatch(sn) || !nameRe.hasMatch(hn)) return null;
    final script = _strMap(j['script']);
    final scheduler = _strMap(j['scheduler']);
    if (script['name'] != sn || scheduler['name'] != hn || (script['source'] ?? '').isEmpty) return null;
    return MtTrafficPlan(scriptName: sn, schedulerName: hn, script: script, scheduler: scheduler);
  }

  /// للإزالة: الاسمان وحدهما.
  static MtTrafficPlan? removeOnly(Object? rm) {
    if (rm is! Map) return null;
    final sn = '${rm['script'] ?? ''}';
    final hn = '${rm['scheduler'] ?? ''}';
    if (!nameRe.hasMatch(sn) || !nameRe.hasMatch(hn)) return null;
    return MtTrafficPlan(scriptName: sn, schedulerName: hn, script: const {}, scheduler: const {});
  }
}

class MtSetupResult {
  const MtSetupResult({required this.method, this.token, this.plan});
  final String method;
  final String? token;
  final MtTrafficPlan? plan;
}

abstract final class MainTrafficApi {
  static const path = '/api/v2/main-traffic';

  static String? _msg(Object? data) => data is Map && data['message'] != null ? '${data['message']}' : null;

  /// null = تعذّر؛ [MainTrafficStatus.off] = غير مفتوحٍ لحسابك أو بلا صلاحيّة عرض الأجهزة.
  static Future<MainTrafficStatus?> status() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path);
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return MainTrafficStatus.fromJson(Map<String, dynamic>.from(d));
      if (r.statusCode == 401 || r.statusCode == 403 || r.statusCode == 404) return MainTrafficStatus.off;
    } on DioException catch (e) {
      final c = e.response?.statusCode;
      if (c == 401 || c == 403 || c == 404) return MainTrafficStatus.off;
      if (kDebugMode) debugPrint('⚠️ main-traffic status: ${e.message}');
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ main-traffic status: $e');
    }
    return null;
  }

  static Future<({MtSetupResult? result, String? message})> setup(
      {required int deviceId, required String iface, required String method, String ros = ''}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$path/setup',
          data: {'device_id': deviceId, 'iface': iface, 'method': method, 'ros': ros});
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) {
        final how = '${d['method'] ?? method}';
        if (how == 'app') return (result: const MtSetupResult(method: 'app'), message: null);
        final token = '${d['token'] ?? ''}';
        final plan = MtTrafficPlan.fromJson(d['plan']);
        if (plan == null || !RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(token)) return (result: null, message: 'ردٌّ غير مفهوم من الخادم');
        return (result: MtSetupResult(method: 'push', token: token, plan: plan), message: null);
      }
      return (result: null, message: _msg(r.data) ?? 'تعذّر الآن — حاول بعد قليل');
    } on DioException catch (e) {
      return (result: null, message: _msg(e.response?.data) ?? 'تعذّر الاتّصال بالخادم');
    } catch (_) {
      return (result: null, message: 'تعذّر الاتّصال بالخادم');
    }
  }

  static Future<bool> installed({required String token, required String ros}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$path/installed', data: {'token': token, 'ros': ros});
      return r.data?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// معدّلاتٌ قرأها التطبيق [{at_ms, rx_bps, tx_bps}] ⇒ عدد ما قُبل (أو null).
  static Future<int?> samples(List<Map<String, int>> list) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$path/samples', data: {'samples': list});
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return (d['accepted'] as num?)?.toInt() ?? 0;
    } catch (_) {}
    return null;
  }

  /// الإزالة عندنا (يُبطل الرمز) ⇒ ما يُحذف من الراوتر.
  static Future<({MtTrafficPlan? remove, String? message})> off() async {
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>(path);
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return (remove: MtTrafficPlan.removeOnly(d['remove']), message: null);
      return (remove: null, message: _msg(r.data) ?? 'تعذّر الآن — حاول بعد قليل');
    } on DioException catch (e) {
      return (remove: null, message: _msg(e.response?.data) ?? 'تعذّر الاتّصال بالخادم');
    } catch (_) {
      return (remove: null, message: 'تعذّر الاتّصال بالخادم');
    }
  }
}
