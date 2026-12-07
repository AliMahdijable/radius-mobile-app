import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import 'api_client.dart';

/// «أجهزة مشتركيك بتطبيق المشترك» (٧ ديسمبر — المالك: «راوتر + نانو جسر… شوف لي وين المشاكل بالضبط» ثمّ «بلش بيهن كلهن»):
/// من لا يقرأ «جهازي» بتطبيق المشترك جهازه، ولماذا، ومن يصلحه. الخادم `GET /api/v2/portal/device-issues` (server/portalDeviceIssues.js)
/// من آخر فحصٍ لكلّ مشترك (portal_netcheck_reports) وما عند الوكيل — بلا عنوانٍ ولا كلمة سرّ. صلاحيّة «الأجهزة» كإعدادات جهاز المشترك.
class DeviceIssue {
  const DeviceIssue({
    required this.idx,
    required this.username,
    required this.kind,
    required this.issue,
    this.via = '',
    this.lastAt,
    this.appVer,
    this.hasIp = false,
    this.vpn,
    this.wifi,
    this.routerFamily,
    this.checks = 1,
  });

  final String idx;
  final String? username;

  /// no_address · port_only · address_dead · wrong_password · need_password · phone_cant_reach · subscriber_entry · locked ·
  /// unsupported · wifi_password · wifi_router (الخادم يرتّبها: ما يصلحه الوكيل أوّلاً).
  final String kind;
  final String issue;
  final String via;
  final DateTime? lastAt;
  final String? appVer;
  final bool hasIp;

  /// حال عنوانه من شبكتك (جولات «تنبيه المشترك» عبر VPN): ok · dead · auth · nomgmt — null = لا قراءة.
  final String? vpn;
  final String? wifi;
  final String? routerFamily;
  final int checks;

  static DeviceIssue? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final idx = raw['idx'];
    if (kind is! String || kind.isEmpty || idx == null) return null;
    final t = raw['last_at'];
    return DeviceIssue(
      idx: '$idx',
      username: raw['username'] is String ? raw['username'] as String : null,
      kind: kind,
      issue: raw['issue'] is String ? raw['issue'] as String : '',
      via: raw['via'] is String ? raw['via'] as String : '',
      lastAt: t is num ? DateTime.fromMillisecondsSinceEpoch(t.toInt()) : null,
      appVer: raw['app_ver'] is String ? raw['app_ver'] as String : null,
      hasIp: raw['has_ip'] == true,
      vpn: raw['vpn'] is String ? raw['vpn'] as String : null,
      wifi: raw['wifi'] is String ? raw['wifi'] as String : null,
      routerFamily: raw['rf'] is String ? raw['rf'] as String : null,
      checks: raw['checks'] is num ? (raw['checks'] as num).toInt() : 1,
    );
  }
}

enum DeviceIssuesState { ok, locked, unavailable, error }

class DeviceIssuesReply {
  const DeviceIssuesReply(this.state,
      {this.days = 30, this.wifiOn = false, this.checked = 0, this.okCount = 0, this.problems = 0, this.away = 0, this.items = const []});

  final DeviceIssuesState state;
  final int days;

  /// مفتاحك «كلمة الواي فاي» بـ«ما يراه مشتركوك».
  final bool wifiOn;

  /// مشتركون فحصوا خلال [days]: كم سليم، وكم بمشكلة، وكم آخر فحصهم كان خارج البيت.
  final int checked;
  final int okCount;
  final int problems;
  final int away;
  final List<DeviceIssue> items;

  static DeviceIssuesReply fromJson(Map<String, dynamic> d) {
    final s = d['summary'] is Map ? d['summary'] as Map : const {};
    int n(Object? v) => v is num ? v.toInt() : 0;
    return DeviceIssuesReply(
      DeviceIssuesState.ok,
      days: n(d['days']) > 0 ? n(d['days']) : 30,
      wifiOn: d['wifi_on'] == true,
      checked: n(s['checked']),
      okCount: n(s['ok']),
      problems: n(s['problems']),
      away: n(s['away']),
      items: [
        if (d['items'] is List)
          for (final x in d['items'] as List)
            if (DeviceIssue.fromJson(x) case final i?) i,
      ],
    );
  }
}

class PortalDeviceIssuesApi {
  PortalDeviceIssuesApi._();

  static Future<DeviceIssuesReply> fetch({int days = 30}) async {
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) return const DeviceIssuesReply(DeviceIssuesState.unavailable);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/portal/device-issues', queryParameters: {'days': days});
      final d = r.data;
      if (r.statusCode == 200 && d != null && d['success'] == true) return DeviceIssuesReply.fromJson(d);
      if (r.statusCode == 403) return const DeviceIssuesReply(DeviceIssuesState.locked);
      if (r.statusCode == 404) return const DeviceIssuesReply(DeviceIssuesState.unavailable); // خادمٌ أقدم
    } on DioException catch (e) {
      final c = e.response?.statusCode;
      if (c == 403) return const DeviceIssuesReply(DeviceIssuesState.locked);
      if (c == 404) return const DeviceIssuesReply(DeviceIssuesState.unavailable);
      if (kDebugMode) debugPrint('⚠️ device issues: $e');
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ device issues: $e');
    }
    return const DeviceIssuesReply(DeviceIssuesState.error);
  }
}
