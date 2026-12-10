import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// «ربط VPN» (٣ نوفمبر — الخادم server/connVpn/agentRoutes.js): حين لا يكون التطبيق على شبكة الوكيل يقيس الخادم أجهزة مشتركيه
/// عبر نفق VPN. لصاحب الحساب وحده (أسرار شبكته)؛ الموظّف يُرفض بالخادم.
///   • ايرث لنك: نفق الشركة يصل كلّ وكلائها — لا ملفّ.
///   • سوبرنت: النفق الدائم لمن يصله، وإلّا الربط التلقائيّ بالملفّ الثالث (يوزره من اسمه والباسورد الموحّد)، أو ملفّه بيوزره.
///   • غيرها: يرفع الوكيل ملفّه (.ovpn) ويُكمل ما ينقصه (يوزر/باسورد، كلمة سرّ المفتاح).
///   • أو فورتي — FortiClient SSL VPN (١٠ ديسمبر، الخادم forti.js): عنوان خادمه ومنفذه ويوزره وكلمة مروره بدل الملفّ؛ الخادم يثبّت بصمة
///     شهادته لحظة الحفظ ويحفظ الإعداد مشفّراً كملفّ الوكيل، فكلّ ما بعده (الفحص، «فحص الآن»، «وضع VPN») كما هو.
///   • أو WireGuard (١٠ ديسمبر، الخادم wg.js): نصّ ملفّ ‎.conf كما يصدّره تطبيق WireGuard أو الراوتر — الخادم يتحقّق منه وينظّفه
///     ويحفظه مشفّراً كملفّ الوكيل (المفتاح الخاصّ لا يرجع أبداً)، ويمرّ منه إلى الشبكات الخاصّة وحدها. زرّه حين يقول الخادم إنّه يقبله (kinds).

class ConnVpnTest {
  const ConnVpnTest({required this.connected, required this.message, this.atMs});
  final bool connected;
  final String message;
  final int? atMs;

  static ConnVpnTest? fromJson(Object? j) {
    if (j is! Map) return null;
    return ConnVpnTest(
      connected: j['connected'] == true,
      message: '${j['message'] ?? ''}',
      atMs: (j['at_ms'] as num?)?.toInt(),
    );
  }
}

class ConnVpnStatus {
  const ConnVpnStatus({
    this.companyLabel,
    this.companyHealthy = false,
    this.autoLabel,
    this.autoUser,
    this.mainLabel,
    this.mainKin,
    this.profileSaved = false,
    this.profileHasAuth = false,
    this.profileError,
    this.profileUser,
    this.profileKind,
    this.fortiHost,
    this.fortiPort,
    this.fortiRealm,
    this.kinds = const [],
    this.wgAddress,
    this.reverse = false,
    this.lastTest,
    this.sweepAtMs,
    this.sweepOnline = 0,
    this.sweepReachable = 0,
    this.sweepReadable = 0,
  });

  /// نفق الشركة الدائم يصل هذا الوكيل (لا ملفّ)
  final String? companyLabel;
  final bool companyHealthy;

  /// الربط التلقائيّ بقالب الشركة (سوبرنت VPN-ALL)
  final String? autoLabel;
  final String? autoUser;

  /// صفحته الرئيسيّة التي تمرّ هذه الصفحة من VPNها (١١ نوفمبر — الحساب نفسه، من مدرائها بساس الشركة): اسمها، ولا ملفّ هنا.
  final String? mainLabel;

  /// `manager`: ليست صفحةً من حسابه بل مديره الرئيسيّ (بالنسب وحده — ١١ نوفمبر، المالك: «خليها بلا موافقة يفتح تلقائي»): مشتركوه
  /// وتنبيههم وحدهما يمرّان من VPNه، وأجهزة صفحته تحتاج ملفّاً لها.
  final String? mainKin;
  final bool profileSaved;
  final bool profileHasAuth;
  final String? profileError;

  /// يوزر الـVPN المحفوظ مع ملفّه (لنافذة «تعديل اليوزر والباسورد» — الباسورد لا يرجع أبداً)
  final String? profileUser;

  /// `ovpn` | `forti` (١٠ ديسمبر) — خادمٌ أقدم لا يقولها ⇒ null (ملفّ OpenVPN)
  final String? profileKind;

  /// فورتي أو WireGuard: عنوان خادمه ومنفذه (والـrealm لفورتي إن كان) — لا بصمة ولا باسورد ولا مفاتيح
  final String? fortiHost;
  final int? fortiPort;
  final String? fortiRealm;

  /// أنواع الـVPN التي يقبلها الخادم (١٠ ديسمبر) — خادمٌ أقدم بلا الحقل ⇒ فارغة: OpenVPN وفورتي وحدهما (لا زرّ WireGuard يُرفض حفظه)
  final List<String> kinds;

  /// WireGuard: عنوان الوكيل داخل النفق (Address)
  final String? wgAddress;
  final bool reverse;
  final ConnVpnTest? lastTest;
  final int? sweepAtMs;
  final int sweepOnline;
  final int sweepReachable;
  final int sweepReadable;

  bool get covered => companyLabel != null;

  /// المحفوظ إعداد فورتي (عنوانٌ ويوزر) لا ملفّ OpenVPN
  bool get isForti => profileSaved && profileKind == 'forti';

  /// «199.74.190.100:4433» لسطر المحفوظ
  String get fortiWhere => fortiHost == null || fortiHost!.isEmpty ? '' : '$fortiHost:${fortiPort ?? 443}';

  /// المحفوظ إعداد WireGuard (نصّ ‎.conf منظّف) لا ملفّ OpenVPN
  bool get isWg => profileSaved && profileKind == 'wg';

  /// الخادم يقبل WireGuard ⇒ زرّه ظاهر
  bool get wgSupported => kinds.contains('wg');

  /// «vpn.company.iq:51820» (نقطة الخادم Endpoint) لسطر المحفوظ
  String get wgWhere => fortiHost == null || fortiHost!.isEmpty ? '' : '$fortiHost:${fortiPort ?? 51820}';

  /// تمرّ من VPN صفحته الرئيسيّة (لا نفق شركةٍ يصلها ولا ملفّ لها) — فحصها بلا ملفّ، والفحص التلقائيّ يتبع الرئيسيّة.
  bool get viaMain => !covered && !profileSaved && mainLabel != null;

  /// تمرّ من VPN مديره الرئيسيّ (المدير الفرعيّ الداخل بحسابه هو) — «مديرك» لا «صفحتك»، ومشتركوه وحدهم.
  bool get viaManager => viaMain && mainKin == 'manager';
  bool get autoLinked => !covered && !profileSaved && !viaMain && autoLabel != null;
  bool get canTest => covered || profileSaved || autoLinked || viaMain;

  /// يفحص الخادم شبكتك عبر الـVPN؟ (المالك ٤ نوفمبر: «منخلي النظام يفحص اذا وكيل… مرابط vpn مالتنا بنظامه») — ربطٌ قائم + «الاتصال
  /// العكسي» مفعّلاً، كقاعدة الخادم (remote_scan). غيره: الفحص من موبايلك وأنت على شبكتك فقط.
  bool get remoteScan => reverse && canTest;

  factory ConnVpnStatus.fromJson(Map<String, dynamic> j) {
    final c = j['company_tunnel'];
    final a = j['auto_link'];
    final m = j['main'];
    final p = j['profile'];
    final s = j['last_sweep'];
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return ConnVpnStatus(
      companyLabel: c is Map ? '${c['label'] ?? ''}' : null,
      companyHealthy: c is Map && c['healthy'] == true,
      autoLabel: a is Map ? '${a['label'] ?? ''}' : null,
      autoUser: a is Map ? a['user']?.toString() : null,
      mainLabel: m is Map ? '${m['label'] ?? ''}' : null,
      mainKin: m is Map ? m['kin']?.toString() : null,
      profileSaved: p is Map && p['saved'] == true,
      profileHasAuth: p is Map && p['has_auth'] == true,
      profileError: p is Map ? p['last_error']?.toString() : null,
      profileUser: p is Map ? p['user']?.toString() : null,
      profileKind: p is Map ? p['kind']?.toString() : null,
      fortiHost: p is Map ? p['host']?.toString() : null,
      fortiPort: p is Map ? (p['port'] as num?)?.toInt() : null,
      fortiRealm: p is Map ? p['realm']?.toString() : null,
      kinds: [for (final k in (j['kinds'] is List ? j['kinds'] as List : const [])) '$k'],
      wgAddress: p is Map ? p['address']?.toString() : null,
      reverse: j['reverse_enabled'] == true,
      lastTest: ConnVpnTest.fromJson(j['last_test']),
      sweepAtMs: s is Map ? (s['at_ms'] as num?)?.toInt() : null,
      sweepOnline: s is Map ? n(s['online']) : 0,
      sweepReachable: s is Map ? n(s['reachable']) : 0,
      sweepReadable: s is Map ? n(s['readable']) : 0,
    );
  }
}

class ConnVpnAnalysis {
  const ConnVpnAnalysis({
    required this.ok,
    required this.errors,
    required this.needsAuth,
    required this.embeddedAuth,
    required this.needsKeyPassword,
    required this.servers,
    this.kind,
  });
  final bool ok;
  final List<String> errors;
  final bool needsAuth;
  final bool embeddedAuth;
  final bool needsKeyPassword;
  final int servers;

  /// `wg` (١٠ ديسمبر): الخادم عرف ملفّ WireGuard رُفع مكان OpenVPN ⇒ الشاشة تفتح نموذج WireGuard بنصّه
  final String? kind;
  bool get isWg => kind == 'wg';

  factory ConnVpnAnalysis.fromJson(Map<String, dynamic> j) => ConnVpnAnalysis(
        ok: j['ok'] == true,
        errors: [for (final e in (j['errors'] as List? ?? const [])) '$e'],
        needsAuth: j['needs_auth'] == true,
        embeddedAuth: j['embedded_auth'] == true,
        needsKeyPassword: j['needs_key_password'] == true,
        servers: (j['servers'] as num?)?.toInt() ?? 0,
        kind: j['kind']?.toString(),
      );
}

class ConnVpnApi {
  ConnVpnApi._();

  static const maxFileBytes = 64 * 1024;

  /// حدّ الخادم لنصّ WireGuard (wg.js: ٨١٩٢ حرفاً)
  static const maxWgBytes = 8 * 1024;

  static String _msg(Object e, String fallback) {
    if (e is DioException) {
      final d = e.response?.data;
      if (d is Map && d['message'] != null) return '${d['message']}';
    }
    return fallback;
  }

  /// null = لا «ربط VPN» لهذا الحساب (موظّف، أو لم يُفتح له «تنبيه المشترك» بعد، أو خادمٌ أقدم).
  static Future<ConnVpnStatus?> status() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/conn-vpn/status');
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return ConnVpnStatus.fromJson(Map<String, dynamic>.from(d));
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 conn-vpn/status: $e');
    }
    return null;
  }

  static Future<({ConnVpnAnalysis? analysis, String? message})> analyze(String ovpn) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/conn-vpn/analyze', data: {'ovpn': ovpn});
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) return (analysis: ConnVpnAnalysis.fromJson(Map<String, dynamic>.from(d)), message: null);
      return (analysis: null, message: r.data?['message']?.toString() ?? 'تعذّر فحص الملفّ');
    } catch (e) {
      return (analysis: null, message: _msg(e, 'تعذّر فحص الملفّ'));
    }
  }

  static Future<({bool ok, String? message})> save({
    required String ovpn,
    String? username,
    String? password,
    String? keyPassword,
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/conn-vpn/profile', data: {
        'ovpn': ovpn,
        if (username != null && username.isNotEmpty) 'username': username,
        if (password != null && password.isNotEmpty) 'password': password,
        if (keyPassword != null && keyPassword.isNotEmpty) 'key_password': keyPassword,
      });
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// فورتي — FortiClient SSL VPN (١٠ ديسمبر): عنوان الخادم كما في FortiClient (يقبل «host:port» والرابط)، والمنفذ ('' = منفذ العنوان أو
  /// 443)، واليوزر، وكلمة المرور ('' = تبقى المحفوظة حين المحفوظ فورتي). الخادم يصافح خادم فورتي ويثبّت شهادته — داخليٌّ أو لا يُصل ⇒
  /// رسالته (BAD_HOST · BAD_PORT · UNREACHABLE · NEEDS_AUTH).
  static Future<({bool ok, String? message})> saveForti({
    required String host,
    String port = '',
    required String username,
    String password = '',
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/conn-vpn/profile', data: {
        'kind': 'forti',
        'host': host.trim(),
        'port': port.trim(),
        'username': username.trim(),
        'password': password,
      });
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// WireGuard (١٠ ديسمبر): نصّ ملفّ ‎.conf كما هو. الخادم يتحقّق منه (المفتاحان، العنوان، [Peer] واحد، نقطة خادمٍ عامّة، شبكاتٌ
  /// خاصّة) وينظّفه ويحفظه مشفّراً — رسالته عند الرفض (BAD_WG · BAD_HOST). لا مصافحة عند الحفظ: «فحص الاتصال» يقولها.
  static Future<({bool ok, String? message})> saveWg({required String conf}) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/conn-vpn/profile', data: {'kind': 'wg', 'conf': conf});
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// «تعديل اليوزر والباسورد» (٥ نوفمبر — المالك: «اتاحة تعديل الملف»): بلا ملفّ ⇒ الخادم يعدّل الملفّ المحفوظ وحده.
  static Future<({bool ok, String? message})> updateCredentials({
    String? username,
    String? password,
    String? keyPassword,
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/conn-vpn/profile', data: {
        if (username != null) 'username': username,
        if (password != null && password.isNotEmpty) 'password': password,
        if (keyPassword != null && keyPassword.isNotEmpty) 'key_password': keyPassword,
      });
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  static Future<({bool ok, String? message})> remove() async {
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('/api/v2/conn-vpn/profile');
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحذف'));
    }
  }

  /// «فحص الاتصال»: اتّصالٌ فعليّ + عيّنة من مشتركيه المتّصلين (≈ دقيقة) — يُستطلع حتى ينتهي.
  static Future<({ConnVpnTest? result, String? message})> test({
    Duration every = const Duration(milliseconds: 2500),
    int maxPolls = 60,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/conn-vpn/test');
      final id = (r.data?['data'] as Map?)?['test_id']?.toString();
      if (id == null || id.isEmpty) return (result: null, message: r.data?['message']?.toString() ?? 'تعذّر الفحص');
      for (var i = 0; i < maxPolls; i++) {
        await Future<void>.delayed(every);
        final p = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/conn-vpn/test/$id');
        final d = p.data?['data'];
        if (d is Map && d['state'] == 'done') return (result: ConnVpnTest.fromJson(d['result']), message: null);
      }
      return (result: null, message: 'الفحص أطول من المعتاد — افتح الصفحة بعد قليل');
    } catch (e) {
      return (result: null, message: _msg(e, 'تعذّر الفحص'));
    }
  }

  static Future<({bool ok, String? message})> reverse(bool on) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/conn-vpn/reverse', data: {'enabled': on});
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }
}
