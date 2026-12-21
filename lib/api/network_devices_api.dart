import 'dart:async';
import 'dart:io' show Platform, Socket;

import 'package:dart_ping/dart_ping.dart';
import 'package:dio/dio.dart';

import 'snmp_client.dart';
import 'package:flutter/foundation.dart';

import '../core/net/device_net.dart';
import '../core/net/vpn_pipe.dart' show PipeDenied;
import '../models/device_region.dart';
import '../models/network_device.dart';
import '../services/device_events.dart';
import 'api_client.dart';
import 'company_route.dart';
import 'device_reach.dart';
import 'mikrotik_api.dart' show MikrotikApi;
import '../core/net/android_ping.dart';
import '../core/net/windows_icmp.dart';
import '../core/platform/app_platform.dart';

export 'device_reach.dart' show DeviceCheck, ReachVia;

/// نتيجة فحصٍ واحد (ping أو خدمة).
typedef Probe3 = ({String status, int? responseMs, double? packetLoss});

/// نتيجة [NetworkDevicesApi.probeDevice]: الحالة (متّصل = يردّ على الشبكة) والزمن والفقدان، و`serviceOk` = ردّت خدمة الإدارة
/// (المنفذ والبيانات المسجّلة) — false مع «متّصل» = يردّ على ping وخدمته لا. (النتيجة الكاملة: [DeviceCheck].)
typedef DeviceProbe = ({String status, int? responseMs, double? packetLoss, bool? serviceOk});

/// نتيجة scan واحدة — تُستهلك من bulk_scan_screen.dart.
class ScanResult {
  final String ip;
  final int openPort;
  final int responseMs;
  final String guessBrand;
  final String guessProtocol;
  final int guessApiPort;

  /// العلامة محسومةٌ من الفحص نفسه: منفذٌ لا يفتحه غيرها (مايكروتك 8728 · 8291) أو ترويسةٌ باسمها — لا حاجة لسؤالٍ آخر عنها.
  final bool brandSure;
  const ScanResult({
    required this.ip,
    required this.openPort,
    required this.responseMs,
    required this.guessBrand,
    required this.guessProtocol,
    required this.guessApiPort,
    this.brandSure = false,
  });
}

/// API client لميزة الأجهزة (Devices Monitoring) — راجع
/// project_devices_monitoring_plan في memory. Slice 1: CRUD + probe.
class NetworkDevicesApi {
  /// GET /api/v2/admin/devices?brand=X&type=Y&status=Z&region_id=N
  /// [regionId]: null = بلا فلتر، 0 = "بدون منطقة" (unassigned)، N>0 = تلك المنطقة.
  static Future<List<NetworkDevice>> list({
    String? brand,
    String? type,
    String? status,
    int? regionId,
  }) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/admin/devices',
        queryParameters: {
          if (brand != null && brand.isNotEmpty) 'brand': brand,
          if (type != null && type.isNotEmpty) 'type': type,
          if (status != null && status.isNotEmpty) 'status': status,
          if (regionId == 0)
            'region_id': 'none'
          else if (regionId != null && regionId > 0)
            'region_id': regionId,
        },
      );
      final data = (r.data?['data'] as List?) ?? const [];
      final rows = data.whereType<Map<String, dynamic>>().toList();
      _noteUpdates(rows);
      return rows.map(NetworkDevice.fromJson).toList();
    } on DioException catch (e) {
      if (kDebugMode) print('❌ NetworkDevicesApi.list: ${e.message}');
      rethrow;
    }
  }

  /// قائمة الأجهزة لمن يبحث فيها عن جهازٍ بعنوانه — تعبئة دخول صفحة جهازٍ فُتحت من عنوانه وحده (سطر «السكتر» بكارت المشترك،
  /// متّصلٌ بسكتر: `DeviceWebSavedLogins.registered`، ٢١ ديسمبر). تُحفظ دقيقةً لكلّ شركة (نقراتٌ متتالية = طلبٌ واحد)، وتُنسى
  /// بأيّ إضافةٍ أو تعديلٍ أو حذفٍ من هذا التطبيق ([DeviceEvents]) — جهازٌ أُضيف للتوّ يُوجد فوراً — وبتغيّر الجلسة
  /// ([invalidateCredentialsCache])؛ والفشل لا يُحفظ. [company]: شركة الصفّ في «كل الشركات» (null = المفتوحة).
  static Future<List<NetworkDevice>> recentList({String? company}) {
    final k = company ?? '';
    final ver = DeviceEvents.changes.value;
    final m = _recentLists[k];
    if (m != null && m.ver == ver && DateTime.now().difference(m.at) < _recentListTtl) return m.list;
    final f = CompanyRoute.pin(company, () => list());
    _recentLists[k] = (list: f, at: DateTime.now(), ver: ver);
    f.then<void>((_) {}, onError: (Object _) {
      if (identical(_recentLists[k]?.list, f)) _recentLists.remove(k);
    });
    return f;
  }

  static final Map<String, ({Future<List<NetworkDevice>> list, DateTime at, int ver})> _recentLists = {};
  static const _recentListTtl = Duration(seconds: 60);

  /// POST /api/v2/admin/devices
  static Future<NetworkDevice> create(Map<String, dynamic> body) async {
    final r = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/v2/admin/devices',
      data: body,
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل إضافة الجهاز');
    }
    DeviceEvents.bump();
    return NetworkDevice.fromJson(r.data!['data'] as Map<String, dynamic>);
  }

  /// PUT /api/v2/admin/devices/:id
  static Future<NetworkDevice> update(int id, Map<String, dynamic> body) async {
    final r = await ApiClient.dio.put<Map<String, dynamic>>(
      '/api/v2/admin/devices/$id',
      data: body,
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل التعديل');
    }
    DeviceEvents.bump();
    return NetworkDevice.fromJson(r.data!['data'] as Map<String, dynamic>);
  }

  /// DELETE /api/v2/admin/devices/:id
  static Future<void> delete(int id) async {
    final r = await ApiClient.dio.delete<Map<String, dynamic>>(
      '/api/v2/admin/devices/$id',
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل الحذف');
    }
    DeviceEvents.bump();
  }

  /// POST /api/v2/admin/devices/bulk-create — يُنشئ مجموعة أجهزة بطلب واحد.
  /// طلب واحد بدل N (يحلّ Cloudflare 429 + سرعة أعلى) + transaction atomic
  /// (كل الأجهزة أو لا شي — لو أي واحد فشل validation → 400 قبل INSERT).
  /// 2026-08-18.
  ///
  /// Body: `{devices: [{...deviceFields}, ...]}` — max 300 لكل طلب.
  /// يُرجع `{created: List<NetworkDevice>, count: int}`.
  static Future<List<NetworkDevice>> bulkCreate(
      List<Map<String, dynamic>> devices) async {
    if (devices.isEmpty) return const [];
    final r = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/v2/admin/devices/bulk-create',
      data: {'devices': devices},
    );
    if (r.data?['success'] != true) {
      final msg = r.data?['message'] ?? 'فشل الإضافة الجماعيّة';
      final errs = r.data?['errors'];
      if (errs is List && errs.isNotEmpty) {
        throw Exception('$msg — ${errs.length} خطأ');
      }
      throw Exception(msg);
    }
    final list = (r.data?['created'] as List?) ?? const [];
    DeviceEvents.bump();
    return list
        .whereType<Map>()
        .map((m) => NetworkDevice.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// POST /api/v2/admin/devices/bulk-delete — يحذف مجموعة بطلب واحد.
  /// طلب واحد بدل N → لا rate-limit من Cloudflare. 2026-08-18.
  /// يرجع `{deleted: int, requested: int}` — لو الاثنين مختلفان يعني
  /// بعض الـids ليست ملك المدير أو ما موجودة (تُتجاهل بصمت في backend).
  static Future<({int deleted, int requested})> bulkDelete(
      List<int> ids) async {
    if (ids.isEmpty) return (deleted: 0, requested: 0);
    final r = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/v2/admin/devices/bulk-delete',
      data: {'ids': ids},
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل الحذف الجماعي');
    }
    final deleted = (r.data?['deleted'] is int)
        ? r.data!['deleted'] as int
        : int.tryParse('${r.data?['deleted']}') ?? 0;
    final requested = (r.data?['requested'] is int)
        ? r.data!['requested'] as int
        : ids.length;
    DeviceEvents.bump();
    return (deleted: deleted, requested: requested);
  }

  /// GET /api/v2/admin/devices/:id/credentials — يفكّ التشفير ويرجع credentials.
  ///
  /// 2026-08-18: **in-memory cache** (60s TTL) لتفادي مشاكل:
  /// - Live Panels تستدعيه كل 8-15s → 60+ req/min على /credentials وحدها
  /// - كل fetch = DB decrypt AES + TLS round-trip → استنزاف موارد + audit spam
  /// - الـcreds لا تتغيّر إلا عند edit → cache 60s آمن جداً
  ///
  /// [forceRefresh] يتخطّى الـcache — يُستعمل بعد edit form save.
  ///
  /// ١٤ ديسمبر (المالك: «اي سويه بنسخة 213» — تخفيف الطلبات بلا نقص بالدقّة): ١٠ دقائق بدل ٦٠ث. الاعتمادات لا تتغيّر إلّا
  /// بتعديل، وكلّ تعديلٍ يُرى: من هذا التطبيق يمسحها فوراً (نموذج الجهاز)، ومن مكانٍ آخر (الموقع، هاتفٌ ثانٍ) يُرى بتغيّر
  /// `updated_at` عند تحميل قائمة الأجهزة، وبفتح صفحة الجهاز، وبالرجوع للتطبيق ([expireCredentials]).
  static final Map<int, ({Map<String, dynamic> creds, DateTime at})>
      _credsCache = {};
  static const _credsCacheTtl = Duration(minutes: 10);

  /// الـcommunity لقراءة SNMP من بيانات الجهاز: `community`، و`pass` لجهازٍ بروتوكوله snmp وحده (سجلٌّ قديم كُتبت فيه بخانة كلمة
  /// المرور قبل الحقل المخصّص). ⛔ جهازٌ بـSSH/telnet/الويب: `pass` كلمة سرّ دخوله — لا تُرسَل كـcommunity بحزم SNMP المكشوفة
  /// (١٩ ديسمبر: بدالة هواوي مسجّلة بـSSH كانت تُقرأ بكلمة سرّ سطر الأوامر). فارغ ⇒ «أدخل الـcommunity».
  static String snmpCommunityOf(Map<String, dynamic> creds, String? protocol) {
    final c = (creds['community'] ?? '').toString().trim();
    if (c.isNotEmpty) return c;
    if ((protocol ?? '').toLowerCase() != 'snmp') return '';
    return (creds['pass'] ?? '').toString().trim();
  }

  static Future<Map<String, dynamic>> getCredentials(int id,
      {bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final cached = _credsCache[id];
      if (cached != null &&
          DateTime.now().difference(cached.at) < _credsCacheTtl) {
        return cached.creds;
      }
    }
    // ٩ نوفمبر (التحقيق R6): الطلب يتعثّر دفعاتٍ عابرة (٥٠٣ بجسمٍ قصير على عدّة مسارات معاً — ٩٩ اليوم، ٦٣ منها خلال ٩
    // دقائق) فكانت كلّ قراءةٍ بلحظتها «لم يُقرأ». العابر (٥٠٢/٥٠٣/٥٠٤ أو انقطاع) يعيده ApiClient نفسه مرّةً (GET)؛ فإن بقي ⇒
    // آخر بياناتٍ صالحة عمرها ≤ ١٠ دقائق (هي نفسها ما لم تُعدَّل — والتعديل يمسحها). الرفض الصريح (٤xx، success:false)
    // والتحديث القسريّ يُرميان كما هما.
    try {
      final c = await _fetchCredentials(id);
      _servedStale.remove(id);
      return c;
    } catch (e) {
      final last = forceRefresh || !_transient(e) ? null : _credsCache[id];
      if (last != null && DateTime.now().difference(last.at) <= _credsStaleOk) {
        _servedStale.add(id);
        return last.creds;
      }
      rethrow;
    }
  }

  /// أجهزةٌ أُعطيت آخر بياناتٍ محفوظة (الخادم تعثّر) — رفض الدخول بها يُقال بسببه لا «تأكّد من الرمز» (المراجعة).
  static final Set<int> _servedStale = {};
  static bool servedStaleCredentials(int id) => _servedStale.contains(id);

  /// آخر `updated_at` رأيناه لكلّ جهاز: تعديلٌ من مكانٍ آخر (هاتفٌ ثانٍ، الحاسبة، موظّف) يغيّره ⇒ تُنسى بيانات دخوله المخبّأة
  /// والاحتياطيّة، فلا يُجرَّب رمزٌ قديم (المراجعة).
  static final Map<int, String> _updatedSeen = {};

  static void _noteUpdates(List<Map<String, dynamic>> rows) {
    for (final m in rows) {
      final id = m['id'] is num ? (m['id'] as num).toInt() : int.tryParse('${m['id']}');
      final u = m['updated_at']?.toString();
      if (id == null || u == null) continue;
      final seen = _updatedSeen[id];
      if (seen != null && seen != u) invalidateCredentialsCache(id);
      _updatedSeen[id] = u;
    }
  }

  /// آخر بيانات صالحة تُستعمل حين يتعثّر الطلب عابراً — أطول من عمر المخبأ (١٠ د) وإلّا لم يبقَ احتياطٌ بعده.
  static const _credsStaleOk = Duration(minutes: 30);

  /// تعديلٌ ربّما جرى من مكانٍ آخر (الموقع، هاتفٌ ثانٍ): أوّل قراءةٍ بعدها تُجلب من الخادم، والمحفوظ يبقى احتياطاً لتعثّرٍ عابر
  /// وحده ([_credsStaleOk]). [id] جهازٌ واحد (فتح صفحته)، وبلاه الكلّ (الرجوع للتطبيق).
  static void expireCredentials([int? id]) {
    final old = DateTime.now().subtract(_credsCacheTtl + const Duration(seconds: 1));
    for (final k in id == null ? _credsCache.keys.toList() : [id]) {
      final c = _credsCache[k];
      if (c != null && c.at.isAfter(old)) _credsCache[k] = (creds: c.creds, at: old);
    }
  }

  /// يبذر المخبأ بعمرٍ معيّن — للاختبار.
  @visibleForTesting
  static void debugSeedCredentials(int id, Map<String, dynamic> creds, DateTime at) =>
      _credsCache[id] = (creds: creds, at: at);

  /// تعثّرٌ عابر كما يعرّفه ApiClient: بوّابةٌ عابرة (٥٠٢/٥٠٣/٥٠٤) أو انقطاعٌ أو مهلة — لا ٥٠٠ (عطلٌ حقيقيّ، فكّ التشفير
  /// مثلاً) ولا رفضٌ صريح (المراجعة).
  static bool _transient(Object e) {
    if (e is! DioException) return false;
    return switch (e.type) {
      DioExceptionType.badResponse => const {502, 503, 504}.contains(e.response?.statusCode),
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout =>
        true,
      DioExceptionType.unknown => e.response == null,
      _ => false,
    };
  }

  static Future<Map<String, dynamic>> _fetchCredentials(int id) async {
    final r = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/v2/admin/devices/$id/credentials',
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل جلب المعلومات');
    }
    final creds = r.data!['credentials'];
    final result =
        (creds is Map<String, dynamic>) ? creds : <String, dynamic>{};
    _credsCache[id] = (creds: result, at: DateTime.now());
    return result;
  }

  /// ٢٤ نوفمبر (N+1 — المالك: «كمل على الباقي»): اعتمادات عدّة أجهزة بطلبٍ واحد (GET /api/v2/admin/devices/credentials?ids=…) —
  /// كانت تُطلب جهازاً جهازاً (١٦ ألف طلب/يوم، حتى ٥٠ بالدقيقة من هاتفٍ واحد). تملأ المخبأ بعمره نفسه، فـ[getCredentials] يجدها ولا
  /// يسأل. ما لم يرجع (جهازٌ ليس للحساب) أو تعذّر الطلب ⇒ لا شيء: كلٌّ يسأل وحده كما كان. خادمٌ أقدم بلا المسار ⇒ يُتذكَّر فلا يُعاد.
  static bool _credsBatchUnsupported = false;
  static const _credsBatchMax = 300;

  static Future<void> prefetchCredentials(Iterable<int> ids) async {
    if (_credsBatchUnsupported) return;
    final now = DateTime.now();
    final need = <int>[];
    for (final id in ids) {
      if (id <= 0 || need.contains(id)) continue;
      final c = _credsCache[id];
      if (c != null && now.difference(c.at) < _credsCacheTtl) continue;
      need.add(id);
    }
    if (need.length < 2) return; // جهازٌ واحد ⇒ طلبه المعتاد يكفي
    for (var i = 0; i < need.length; i += _credsBatchMax) {
      final chunk = need.skip(i).take(_credsBatchMax).toList();
      try {
        final r = await ApiClient.dio.get<dynamic>(
          '/api/v2/admin/devices/credentials',
          queryParameters: {'ids': chunk.join(',')},
        );
        final code = r.statusCode ?? 0;
        if (code == 404 || code == 405) {
          _credsBatchUnsupported = true;
          return;
        }
        final data = r.data;
        if (data is! Map || data['success'] != true) continue;
        final creds = data['credentials'];
        if (creds is! Map) continue;
        final at = DateTime.now();
        for (final id in chunk) {
          final v = creds['$id'];
          if (v is! Map) continue;
          _credsCache[id] = (creds: Map<String, dynamic>.from(v), at: at);
          _servedStale.remove(id);
        }
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 404 || code == 405) {
          _credsBatchUnsupported = true;
          return;
        }
      } catch (_) {
        // أفضل جهد — كلٌّ يسأل وحده كما كان
      }
    }
  }

  @visibleForTesting
  static void debugResetCredentialsBatch() => _credsBatchUnsupported = false;

  /// يمسح cache creds لجهاز معيّن (بعد edit save) أو الكل (بعد logout).
  static void invalidateCredentialsCache([int? id]) {
    _recentLists.clear(); // قائمة البحث بالعنوان لا تعبر لجلسةٍ أخرى ولا تبقى بعد تعديل جهاز
    if (id == null) {
      _credsCache.clear();
      _servedStale.clear();
      _updatedSeen.clear();
    } else {
      _servedStale.remove(id);
      _credsCache.remove(id);
    }
  }

  /// Local probe محلّي — يستعمل TCP كأولوية (أدقّ من ICMP على iOS)
  /// مع fallback على ICMP لو الـport مجهول.
  ///
  /// **iOS ICMP quirk**: dart_ping على iOS يرجع بيانات مزيّفة أحياناً
  /// (نفس latency=156ms لكل الأجهزة، أو "online" لأجهزة offline).
  /// السبب: iOS يمنع raw ICMP sockets بدون entitlement خاصّ، فالمكتبة
  /// تلجأ لـfallback غير موثوق.
  ///
  /// **الحل**: TCP connect probe:
  ///   - سريع (~1-100ms على LAN)
  ///   - دقيق (successful connect = server-side pipeline يستجيب)
  ///   - يعمل على iOS + Android بلا permissions
  ///
  /// نستعمل [tcpPort] لو متوفّر (Mikrotik=8728، UBNT=22، Mimosa=161).
  /// ICMP fallback فقط لأجهزة بلا port معروف.
  static Future<({String status, int? responseMs, double? packetLoss})>
      localIcmpPing({
    required String ip,
    int count = 3,
    Duration timeout = const Duration(seconds: 2),
    int? tcpPort, // نُفضّله على ICMP
    /// يُستعمل حين يكون [tcpPort] هو ١٦١. الافتراضيّ يكفي معظم الأجهزة،
    /// ومن غيّرها يُمرّر قيمته المخزَّنة.
    String snmpCommunity = 'public',
  }) async {
    // ── 1. SNMP probe (منفذ ١٦١) ──
    //
    // 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «كلّ الميموسات ما تشتغل». والسبب أنّ **١٦١
    // منفذ UDP**، وفحص TCP عليه يُردّ بـ`Connection refused` دائماً —
    // لا لأنّ الجهاز ساقط بل لأنّه لا يستمع بـTCP أصلاً.
    //
    // فكان ٣٠ جهازاً من ٣١ يُعرَض «غير متّصل» أبداً، وهي حالةٌ قائمة
    // منذ إضافة دعم SNMP لا عطلٌ جديد.
    //
    // والعلاج ليس ICMP: استعلام SNMP حقيقيّ يُثبت أنّ **الخدمة** حيّة
    // وأنّ الـcommunity صحيحة، لا أنّ العنوان يردّ فحسب.
    if (tcpPort == 161) {
      return _snmpProbe(
          ip: ip, port: tcpPort!, community: snmpCommunity, timeout: timeout);
    }
    // ── 2. TCP probe ──
    if (tcpPort != null && tcpPort > 0) {
      return _tcpProbe(ip: ip, port: tcpPort, timeout: timeout);
    }
    // ── 3. ICMP fallback (لو ما فيه port) ──
    return _icmpProbe(ip: ip, count: count, timeout: timeout);
  }

  /// يفحص جهازاً: هل يردّ على الشبكة، وهل ردّت خدمة إدارته المسجّلة.
  ///
  /// ⚠️ نقطة واحدة لاختيار طريقة الفحص. كانت الشاشتان تكتبان
  /// `tcpPort: d.apiPort ?? d.port` كلٌّ على حدة — فحين اتّضح أنّ ١٦١
  /// منفذ UDP لا TCP كان لا بدّ من إصلاح موضعين، وهو بالضبط ما يجعل
  /// أحدهما يُنسى.
  ///
  /// ٣٠ أكتوبر — المالك (زرّ «فحص الآن (ping)» على أولتي بـSNMP:444): «ان كان الجهاز خطا معلومات او اي شي ثاني مفترض ان يرد
  /// فحص البنك لان رح يربك الوكيل ان الجهاز فاصل». ١ نوفمبر: «اذا الجهاز حتى لو ما مضيوف صح المفروض تخلي زر فحص الجهاز بالبنك
  /// يرد». «متّصل» = الجهاز يردّ على الشبكة: خدمته **أو** ping حقيقيّ (أندرويد/الماك/ويندوز — [icmpUsable]) **أو** منفذ إدارةٍ
  /// شائعٌ لعلامته ([DeviceReach]: iOS بلا ping، أو جهازٌ يحجبه). و`serviceOk` يقول هل ردّت خدمته المسجّلة — false مع «متّصل»
  /// = الإعدادات خطأ لا الجهاز مفصول.
  ///   • الدوريّ (القائمة/البطاقات): الخدمة أوّلاً (أخفّ)، فحزمة ping واحدة حين لا تردّ؛ وحيث لا ping أصلاً (iOS) منافذ الإدارة
  ///     الشائعة بلا منافذ الدخول المحميّة. (حيث يصلح ping لا تُمسح المنافذ دوريّاً: جهازٌ مطفأ كان سيدفع مهلةً ثالثة كلّ جولة —
  ///     والسرعة أوّلاً؛ الزرّ يمسحها.)
  ///   • الزرّ ([ping]): [checkDevice] — ثلاث حزم ping والخدمة والمنافذ معاً.
  static Future<DeviceProbe> probeDevice(NetworkDevice d, {bool ping = false}) async {
    if (ping) {
      final c = await checkDevice(d);
      return (status: c.status, responseMs: c.latencyMs, packetLoss: c.packetLoss, serviceOk: c.serviceOk);
    }
    final s = await _service(d);
    if (s.status == 'online') return (status: 'online', responseMs: s.responseMs, packetLoss: s.packetLoss, serviceOk: true);
    final icmp = icmpUsableFor(d.ip) ? await icmpProbe(d.ip, 1) : null;
    final hit = icmp != null
        ? null
        : await DeviceReach.sweep(d.ip, DeviceReach.portsFor(d, periodic: true, exclude: {d.apiPort ?? d.port}));
    final c = DeviceReach.decide(icmp: icmp, service: s, hit: hit);
    return (status: c.status, responseMs: c.latencyMs, packetLoss: c.packetLoss, serviceOk: c.serviceOk);
  }

  /// «فحص الآن (ping)» وفحص ما بعد الحفظ: الـping ([pings] حزمة) وخدمة الإدارة المسجّلة ومنافذ الإدارة الشائعة **معاً** —
  /// فيردّ الجهاز ولو كانت علامته أو منفذه أو بياناته المسجّلة خطأ، وبزمنه.
  static Future<DeviceCheck> checkDevice(NetworkDevice d, {int pings = 3}) async {
    final port = d.apiPort ?? d.port;
    final (ping, svc, hit) = await (
      icmpUsableFor(d.ip) ? icmpProbe(d.ip, pings).then<Probe3?>((r) => r) : Future<Probe3?>.value(null),
      _service(d),
      DeviceReach.sweep(d.ip, DeviceReach.portsFor(d, exclude: {port}), allowGuarded: true),
    ).wait;
    return DeviceReach.decide(icmp: ping, service: svc, hit: hit);
  }

  /// خدمة الإدارة المسجّلة (منفذ السجلّ وبروتوكوله) — للاختبار: نتيجةٌ جاهزة بلا شبكة.
  @visibleForTesting
  static Future<Probe3> Function(NetworkDevice d)? debugService;

  /// خدمة الإدارة المسجّلة بالطريقة المناسبة **لبروتوكولها**.
  ///
  /// وأجهزة SNMP تحتاج الـcommunity المخزَّنة: `public` تكفي معظمها،
  /// لكنّ من غيّرها يبدو ساقطاً أبداً. والجلب مخزَّن ٦٠ ثانية فلا يكلّف
  /// طلباً في كلّ جولة.
  static Future<Probe3> _service(NetworkDevice d) async {
    final fake = debugService;
    if (fake != null) return fake(d);
    final port = d.apiPort ?? d.port;
    // SNMP (UDP) بالـcommunity: المنفذ ١٦١ أو جهازٌ بروتوكوله SNMP على منفذٍ آخر — فحص TCP لمنفذ SNMP لا يردّ أبداً.
    final snmp = port == 161 || d.protocol == 'snmp';
    // ⚠️ بلا اشتراط `hasCredentials`: جهاز SNMP يحمل community مخزَّنةً
    // دون أن تُحسب «اعتماداً» في النموذج، واشتراطها يُعيدنا إلى
    // `public`. وروجي تمنعه في فيرمويرها، فيُعرَض جهازٌ حيٌّ «مفصولاً»
    // وهو يبثّ بياناته في اللوحة تحته. ٢٠٢٦-٠٩-٢٨.
    var community = 'public';
    if (snmp) {
      try {
        final creds = await getCredentials(d.id);
        final c = (creds['community'] ?? '').toString();
        if (c.isNotEmpty) community = c;
      } catch (_) {
        // فشل الجلب لا يمنع الفحص — نجرّب الافتراضيّة.
      }
    }
    // الشاهد على منفذ الخدمة يُسأل **مع** الخدمة لا بعدها (محفوظٌ ٣٠ث ومشتركٌ بين الأجهزة) — لا يُبطئ الجولة.
    final witness = !snmp && port > 0 && !DeviceNet.viaPipe(d.ip);
    if (witness) unawaited(DeviceReach.canary(port));
    final Probe3 s = await (snmp
        ? (port == 161
            ? localIcmpPing(ip: d.ip, tcpPort: port, snmpCommunity: community)
            : _snmpProbe(ip: d.ip, port: port, community: community, timeout: const Duration(seconds: 2)))
        : d.brand == 'mikrotik'
            ? mikrotikProbe(d.ip, port, MikrotikApi.fallbackPorts(protocol: d.protocol, apiPort: d.apiPort))
            : localIcmpPing(ip: d.ip, tcpPort: port, snmpCommunity: community));
    // وسيط الموبايل يقبل منفذ الويب عن أيّ عنوان (80 · 443 · 8080) — وقد يقبل غيره: ١٥ ديسمبر، سكترٌ على منفذ ٢٢ «يردّ» من آيفون
    // خارج شبكة الوكيل وصفحته لا تفتح. الاتّصال وحده ليس ردّاً من الجهاز حتى يشهد الشاهد ([DeviceReach.counts]).
    if (witness && s.status == 'online' && !await DeviceReach.trusts(port, PortReply.open, ip: d.ip)) {
      return (status: 'offline', responseMs: null, packetLoss: 100.0);
    }
    return s;
  }

  /// ping حقيقيّ يصلح هنا؟ أندرويد والماك (أمر ping) وويندوز (windows_icmp) نعم؛ iOS لا — dart_ping بلا تنفيذٍ موثوقٍ عليه
  /// (راجع [localIcmpPing]) فيثبت الوصول هناك بمنافذ الإدارة الشائعة ([DeviceReach]).
  static bool get icmpUsable => debugIcmpUsable ?? (!kIsWeb && !Platform.isIOS);
  @visibleForTesting
  static bool? debugIcmpUsable;

  /// ping لهذا العنوان: بـ«وضع VPN» ينفّذه الخادم من داخل النفق (على الآيفون أيضاً — ٧ نوفمبر)، وإلّا [icmpUsable].
  static bool icmpUsableFor(String ip) => (debugIcmpUsable == null && DeviceNet.viaPipe(ip)) || icmpUsable;

  /// ping بعدد الحزم ⇒ نتيجة [_icmpProbe] (قابلٌ للحقن في الاختبار).
  @visibleForTesting
  static Future<Probe3> Function(String ip, int count) icmpProbe =
      (ip, count) => _icmpProbe(ip: ip, count: count, timeout: const Duration(seconds: 2));

  /// الـping والخدمة ⇒ الحالة: ردّ الـping = متّصل بزمنه وفقدانه (والخدمة تُقال في serviceOk)؛ لا ping (جدارٌ يحجبه) والخدمة تردّ
  /// = متّصل بزمن الخدمة بلا «فقدان» (لا 100% مع «متّصل»)؛ لا هذا ولا ذاك = مفصول. (الحكم الكامل مع المنافذ: [DeviceReach.decide].)
  @visibleForTesting
  static DeviceProbe combineProbes(Probe3 ping, Probe3 svc) {
    final c = DeviceReach.decide(icmp: ping, service: svc);
    return (status: c.status, responseMs: c.latencyMs, packetLoss: c.packetLoss, serviceOk: c.serviceOk);
  }

  /// رفضُ الاتّصال (RST): ردٌّ من الجهاز — أو من وسيطٍ بالطريق؛ فلا يُثبت وحده أنّه حيّ.
  static bool _refused(Object e) => DeviceReach.isRefused(e);

  /// المنافذ معاً: أوّل اتّصالٍ ينجح ⇒ زمنه؛ وإلّا null، مع «رُفض أحدها؟» وزمن أوّل رفض. لا ينتظر أبطأها.
  /// اتّصال TCP لفحوص الخدمة ([_connectAny]) — الاختبار يحقن مهلةً لمنفذٍ بعينه (لا منفذ «صامتاً» على 127.0.0.1).
  @visibleForTesting
  static Future<Socket> Function(String ip, int port, Duration timeout)? debugTcpConnect;
  static Future<Socket> _tcpConnect(String ip, int port, Duration timeout) => DeviceNet.connect(ip, port, timeout: timeout);

  static Future<({int? ms, bool refused, int? refusedMs})> _connectAny(String ip, List<int> ports, Duration timeout) {
    final done = Completer<({int? ms, bool refused, int? refusedMs})>();
    if (ports.isEmpty) return Future.value((ms: null, refused: false, refusedMs: null));
    final sw = Stopwatch()..start();
    var left = ports.length;
    int? refusedMs;
    for (final p in ports) {
      (debugTcpConnect ?? _tcpConnect)(ip, p, timeout).then((s) {
        final ms = DeviceNet.connectMs(s) ?? sw.elapsedMilliseconds;
        s.destroy();
        if (!done.isCompleted) done.complete((ms: ms, refused: refusedMs != null, refusedMs: refusedMs));
      }, onError: (Object e) {
        if (_refused(e)) {
          refusedMs ??= sw.elapsedMilliseconds;
        } else if (kDebugMode) {
          print('⚠️ tcpProbe $ip:$p failed: $e');
        }
        left -= 1;
        if (left == 0 && !done.isCompleted) done.complete((ms: null, refused: refusedMs != null, refusedMs: refusedMs));
      });
    }
    return done.future;
  }

  /// آخر تثبيتٍ بطريقٍ بديل لكلّ جهاز («ip|منفذ») — مرّةً كلّ [_altEvery] على الأكثر.
  static final Map<String, ({DateTime at, bool ok})> _altReach = {};
  static const _altEvery = Duration(minutes: 5);

  @visibleForTesting
  static void resetAltReachForTest() => _altReach.clear();

  /// مايكروتك: منفذه المسجَّل كما كان؛ فإن **رفضه** الجهاز (حيٌّ وأقفل الـAPI) ثُبِّت باتّصالٍ على طرق قراءته الأخرى
  /// ([MikrotikApi.fallbackPorts]: SSH · الويب المشفّر) مرّةً كلّ ٥ دقائق على الأكثر — لا طرق 22 مع كلّ فحصٍ دوريّ (٢٠ث)
  /// فقواعد «حماية التخمين» الشائعة تحظر عنوان المدير. الرفض وحده لا يكفي (وسيطٌ بالطريق قد يردّه)، والمهلة = مفصول.
  /// ٣٠ أكتوبر: جهازٌ أقفل الـAPI وفتح SSH كان «مفصولاً · فقدان الحزم 100%» واللوحة تقرؤه حيّاً عبر SSH.
  @visibleForTesting
  static Future<({String status, int? responseMs, double? packetLoss})> mikrotikProbe(
    String ip,
    int port,
    List<int> alternates, {
    Duration timeout = const Duration(seconds: 2),
    bool? piped,
  }) async {
    const ({String status, int? responseMs, double? packetLoss}) down = (status: 'offline', responseMs: null, packetLoss: 100.0);
    final r = await _connectAny(ip, [port], timeout);
    if (r.ms != null) return (status: 'online', responseMs: r.ms, packetLoss: 0.0);
    final alt = alternates.where((p) => p != port).toList();
    // «وضع VPN» (٢١ ديسمبر): مهلة المنفذ المسجّل من داخل نفق الوكيل = جدارٌ يحجبه عن غير شبكته لا جهازٌ مطفأ، ولا وسيط موبايلٍ بالطريق
    // يختلق اتّصالاً ⇒ تُسأل طرق القراءة الأخرى كالرفض حرفاً (مرّةً كلّ [_altEvery]). القياس: ٣٥ مايكروتك من ٢٨٣ جهازاً لثلاثة وكلاء —
    // 8728 و8729 مهلة، و22 و80 مفتوحان، وقراءة SSH بالاعتماد المحفوظ نجحت (RouterOS 6.45 و6.48 و7.2). خارج الممرّ: المهلة = مفصول كما
    // كانت ([piped] يحقنه الاختبار).
    final viaPipe = piped ?? DeviceNet.viaPipe(ip);
    if ((!r.refused && !viaPipe) || alt.isEmpty) return down;
    final key = '$ip|$port';
    final seen = _altReach[key];
    if (seen != null && DateTime.now().difference(seen.at) < _altEvery) {
      return seen.ok ? (status: 'online', responseMs: r.refusedMs, packetLoss: 0.0) : down;
    }
    final a = await _connectAny(ip, alt, timeout);
    if (_altReach.length > 500) _altReach.remove(_altReach.keys.first);
    _altReach[key] = (at: DateTime.now(), ok: a.ms != null);
    return a.ms != null ? (status: 'online', responseMs: a.ms, packetLoss: 0.0) : down;
  }

  /// `sysUpTime.0` — أخفّ استعلام قياسيّ، تدعمه كلّ أجهزة SNMP.
  static const _oidSysUpTime = '1.3.6.1.2.1.1.3.0';

  /// فحص SNMP على UDP — نجاحه يعني أنّ الخدمة تردّ والـcommunity صحيحة.
  ///
  /// ⚠️ لا نفرّق بين «الجهاز ساقط» و«الـcommunity خطأ»: كلاهما صمت على
  /// UDP. والنتيجة `offline` في الحالتين — وهو ما يراه المستخدم فعلاً.
  static Future<({String status, int? responseMs, double? packetLoss})>
      _snmpProbe({
    required String ip,
    required int port,
    required String community,
    required Duration timeout,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final snmp = SnmpV2c(
        host: ip,
        port: port,
        community: community,
        timeout: timeout,
      );
      final r = await snmp.get([_oidSysUpTime]);
      sw.stop();
      if (r.isEmpty) {
        return (status: 'offline', responseMs: null, packetLoss: 100.0);
      }
      return (
        status: 'online',
        // عبر ممرّ «وضع VPN»: زمن الردّ من داخل النفق (كأنّه على شبكة الوكيل)
        responseMs: (DeviceNet.viaPipe(ip) ? DeviceNet.udpMs(ip) : null) ?? sw.elapsedMilliseconds,
        packetLoss: 0.0
      );
    } catch (e) {
      if (kDebugMode) print('⚠️ snmpProbe $ip:$port failed: $e');
      return (status: 'offline', responseMs: null, packetLoss: 100.0);
    }
  }

  /// TCP connect probe — أدقّ probe للأجهزة على LAN.
  /// نجاح = الجهاز يقبل connections على هذا الـport (بمعنى: online + السيرفس شغّال).
  /// فشل = timeout أو refused → offline. (الاتّصال عبر [DeviceReach.connect] — يُحقن في الاختبار.)
  static Future<({String status, int? responseMs, double? packetLoss})>
      _tcpProbe({
    required String ip,
    required int port,
    required Duration timeout,
  }) async {
    final a = await DeviceReach.connect(ip, port, timeout);
    if (a.reply == PortReply.open) {
      return (status: 'online', responseMs: a.ms, packetLoss: 0.0);
    }
    if (kDebugMode) print('⚠️ tcpProbe $ip:$port ${a.reply.name}');
    return (status: 'offline', responseMs: null, packetLoss: 100.0);
  }

  /// ICMP ping — fallback لو ما نعرف الـport.
  static Future<({String status, int? responseMs, double? packetLoss})>
      _icmpProbe({
    required String ip,
    required int count,
    required Duration timeout,
  }) async {
    try {
      // «وضع VPN» (٧ نوفمبر — المالك: «كانما الوكيل يفعل vpn خارجي»): البنك من داخل نفق الوكيل — ICMP لا يمرّ بممرّ TCP
      if (DeviceNet.viaPipe(ip)) {
        final times = await DeviceNet.ping(ip, count: count, timeout: timeout);
        if (times.isEmpty) return (status: 'offline', responseMs: null, packetLoss: 100.0);
        final avg = (times.reduce((a, b) => a + b) / times.length).round();
        return (status: 'online', responseMs: avg, packetLoss: ((count - times.length).clamp(0, count) / count) * 100.0);
      }
      // بيانات الجوّال وحدها (4G بلا واي فاي ولا VPN): لا طريق إلى عنوانٍ خاصّ — ردّ ICMP عندها من شبكة المشغّل لا من الجهاز
      // (١٦ ديسمبر — المالك: «البنك الوهمي… مكنك 4g وبدون اي اتّصال عكسي يظهر ايبي بي بنك»). [LanPath]
      if (await DeviceNet.noLanRoute(ip)) {
        return (status: 'offline', responseMs: null, packetLoss: 100.0);
      }
      if (AppPlatform.isWindows) {
        // ويندوز: من النظام مباشرةً (windows_icmp.dart) — لا نافذة سوداء تومض مع كلّ فحص، ولا
        // ردودٌ مترجمة (ويندوز العربيّ) يعجز عنها محلّل ping فيبدو الجهاز «مفصولاً».
        final times = await WindowsIcmp.ping(ip, count: count, timeout: timeout);
        if (times.isEmpty) {
          return (status: 'offline', responseMs: null, packetLoss: 100.0);
        }
        final avg = (times.reduce((a, b) => a + b) / times.length).round();
        return (
          status: 'online',
          responseMs: avg,
          packetLoss: ((count - times.length) / count) * 100.0,
        );
      }
      if (!kIsWeb && Platform.isAndroid && !AppPlatform.isUnderTest) {
        // أندرويد: الأمر نفسه وقراءة سطوره ([AndroidPing]) — ping أندرويد يطبع خطأ «الجهاز غير قابل للوصول» من الراوتر ردّاً من الجهاز
        // («time=0.000 ms» ثمّ «wrong data byte») ودart_ping يعدّه ردّاً: جهازٌ مفصول كان «متّصلاً · 0 ms» (المالك ٤ نوفمبر).
        final good = await AndroidPing.ping(ip, count: count, timeout: timeout);
        if (good.isEmpty) {
          return (status: 'offline', responseMs: null, packetLoss: 100.0);
        }
        final avg = (good.reduce((a, b) => a + b) / good.length).round();
        return (status: 'online', responseMs: avg, packetLoss: ((count - good.length).clamp(0, count) / count) * 100.0);
      }
      final ping = Ping(ip, count: count, timeout: timeout.inSeconds);
      final times = <int>[];
      int received = 0;
      await for (final event in ping.stream) {
        if (event is PingResponse) {
          // ردٌّ بزمنٍ صفر أو أطول من المهلة ليس من الجهاز (خطأ ICMP مقروءٌ ردّاً — راجع [AndroidPing])
          final t = event.time;
          if (t != null && t > Duration.zero && t <= timeout + const Duration(milliseconds: 500)) {
            times.add(t.inMilliseconds);
            received++;
          }
        } else if (event is PingSummary) {
          break;
        }
      }
      if (received == 0) {
        return (status: 'offline', responseMs: null, packetLoss: 100.0);
      }
      final avg = (times.reduce((a, b) => a + b) / times.length).round();
      final loss = ((count - received) / count) * 100.0;
      return (status: 'online', responseMs: avg, packetLoss: loss);
    } catch (e) {
      if (kDebugMode) print('⚠️ icmpProbe $ip failed: $e');
      return (status: 'offline', responseMs: null, packetLoss: 100.0);
    }
  }

  /// POST /api/v2/admin/devices/:id/probe-result — يحفظ نتيجة الـprobe على السيرفر
  static Future<void> saveProbeResult({
    required int deviceId,
    required String status,
    int? responseMs,
  }) async {
    try {
      await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/admin/devices/$deviceId/probe-result',
        data: {'status': status, 'response_ms': responseMs},
      );
    } on DioException catch (e) {
      if (kDebugMode) print('⚠️ saveProbeResult: ${e.message}');
      // لا نـthrow — الفحص المحلّي نجح، حفظ النتيجة ثانوي
    }
  }

  /// يرسل نتائج جولة الفحص **كلّها** في طلب واحد.
  ///
  /// 🐛 ما يُصلحه: [saveProbeResult] أعلاه كانت تُستدعى مرّة لكلّ جهاز.
  /// بحساب ٨٠ جهازاً وجولة كلّ ٢٠ ثانية = **٢٤٠ طلباً في الدقيقة من
  /// هاتف واحد**، متواصلةً ما دامت الصفحة مفتوحة. وCloudflare سبق أن
  /// ردّ ٤٢٩ على هذا المشروع في الإنشاء الجماعيّ.
  ///
  /// يعيد `true` إن قبِلها الخادم — والاستدعاء يبقى ثانويّاً: الفحص
  /// المحلّيّ نجح أصلاً، وفشل الحفظ لا يُبطله.
  static Future<bool> saveProbeResults(
      List<({int id, String status, int? responseMs})> results) async {
    final code = await postProbeResults(results);
    return code >= 200 && code < 300;
  }

  /// كـ[saveProbeResults] ويعيد رمز ردّ الخادم (0 = لم يصله الطلب) — لمراقبة الحاسبة بالخلفيّة ([DeskDeviceWatch]): 403 و409
  /// يوقفانها مدّةً بدل أن تعيد كلّ جولة. [client] يقول للخادم من أرسل الدفعة (`desk` = الحاسبة بالخلفيّة)؛ خادمٌ أقدم يتجاهله.
  static Future<int> postProbeResults(
      List<({int id, String status, int? responseMs})> results, {String? client}) async {
    if (results.isEmpty) return 200;
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/admin/devices/probe-results',
        data: {
          'results': [
            for (final r in results)
              {'id': r.id, 'status': r.status, 'response_ms': r.responseMs},
          ],
          if (client != null) 'client': client,
        },
      );
      return r.statusCode ?? 200;
    } on DioException catch (e) {
      if (kDebugMode) print('⚠️ saveProbeResults: ${e.message}');
      return e.response?.statusCode ?? 0;
    }
  }

  /// نسبة التشغيل والتذبذب لآخر [hours] ساعة — من `device_status_history`.
  /// يعيد خريطة `deviceId → (onlinePct, flaps)`؛ الجهاز بلا تاريخ يغيب
  /// عن النتيجة (لا نُلفّق صفراً لجهاز لم نرصده بعد).
  static Future<Map<int, ({double onlinePct, int flaps})>> fetchUptime(
      List<int> ids, {int hours = 24}) async {
    if (ids.isEmpty) return {};
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/admin/devices/uptime',
        queryParameters: {'ids': ids.join(','), 'hours': hours},
      );
      final raw = r.data?['uptime'];
      if (raw is! Map) return {};
      return {
        for (final e in raw.entries)
          if (int.tryParse('${e.key}') != null && e.value is Map)
            int.parse('${e.key}'): (
              onlinePct: ((e.value as Map)['onlinePct'] as num?)?.toDouble() ?? 0,
              flaps: ((e.value as Map)['flaps'] as num?)?.toInt() ?? 0,
            ),
      };
    } on DioException catch (e) {
      if (kDebugMode) print('⚠️ fetchUptime: ${e.message}');
      return {};
    }
  }

  // ══════════════════════════════════════════════════════════
  // Bulk IP scan (2026-08-18)
  // TCP-connect probing لكل الـIPs في /24 على 6 ports شائعة.
  // نُشخّص البراند/البروتوكول من أول port يفتح.
  // ══════════════════════════════════════════════════════════

  /// Port fingerprints — أوّل port ينجح يحدّد التخمين المبدئي.
  /// الترتيب مهمّ: نجرّب المميّز أوّلاً (8728 قبل 22).
  // ⚠️ الترتيب **حاسم**: الحلقة تتوقّف عند أوّل منفذٍ مفتوح، وقراءة
  // الترويسة لا تجري إلّا على ٢٢ و٢٣. فمنافذ الإدارة المميِّزة تسبق
  // منافذ الويب العامّة.
  //
  // 🐛 كان ٢٣ في آخر القائمة بعد ٤٤٣ و٨٠: وسويتش سسكو لا يفتح ٢٢
  // (مثل جهازنا في الميدان) يفتح ٨٠ لأنّ IOS يشغّل `ip http server`
  // افتراضيّاً — فتتوقّف الحلقة عند ٨٠ ولا تبلغ ٢٣ أبداً، فلا تُقرأ
  // ترويسة ولا يُعرَف البراند: يُضاف الجهاز «other» بنوع «other».
  // فكشفُ الترويسة كان صحيحاً لكنّه لا يُبلَغ أصلاً.
  //
  // ١٣ ديسمبر: ١٦١ خرج (SNMP منفذ UDP — اتّصال TCP به لا يُفتح أبداً، فكان يُكلّف مهلةً لكلّ عنوانٍ ساكت بلا فائدة) ودخل 8291
  // (Winbox): مايكروتك أُغلق فيه الـAPI يُعرف به بدل أن يُحسب «يوبيكويتي» من SSH أو «ميموسا» من الويب.
  static const List<int> scanPorts = [8728, 8291, 22, 23, 443, 80];

  /// منافذ لا يفتحها إلّا مايكروتك: API ثمّ Winbox.
  static const mikrotikPorts = {8728, 8291};

  /// خمّن brand + protocol + apiPort من أوّل port فُتح — والطريق من [NetworkDeviceLabels.autoRoute] (كما تُقرأ العلامة).
  static ({String brand, String protocol, int apiPort, bool sure}) guessDeviceFromPort(
      int port, {String? banner}) {
    // الترويسة تسبق المنفذ: المنفذ ٢٢ يقول «فيه SSH» لا «هذا UBNT».
    final fromBanner = banner == null ? null : brandFromBanner(banner);
    final sure = fromBanner != null || mikrotikPorts.contains(port);
    final brand = fromBanner ??
        switch (port) {
          8728 || 8291 => 'mikrotik',
          22 => 'ubnt',
          443 => 'mimosa',
          _ => 'other',
        };
    final route = NetworkDeviceLabels.autoRoute(brand, openPort: port);
    return (brand: brand, protocol: route.protocol, apiPort: route.port, sure: sure);
  }

  /// يستنتج الصانع من ترويسة الخدمة.
  ///
  /// الأجهزة تُعرّف نفسها عند أوّل اتّصال **بلا أن نسألها**: SSH يرسل
  /// سطر النسخة فوراً، وTelnet يرسل محثّه بعد تفاوض IAC. التخمين
  /// بالمنفذ وحده يجعل كلّ ما فتح ٢٢ «UBNT» — وسويتش سسكو منها.
  ///
  /// مُلتقَطٌ من جهازين حقيقيّين:
  /// - `SSH-2.0-Cisco-1.25`
  /// - `\xff\xfb\x01…\r\n\r\nUser Access Verification\r\n\r\nUsername: `
  ///
  /// يرجع `null` حين لا تحسم الترويسة شيئاً، فيعود القرار للمنفذ.
  static String? brandFromBanner(String banner) {
    final b = banner.toLowerCase();
    if (b.isEmpty) return null;

    // سسكو: اسمها في ترويسة SSH، أو عبارتها الكلاسيكيّة في Telnet.
    if (b.contains('cisco') ||
        b.contains('user access verification')) {
      return 'cisco';
    }
    // RouterOS: ترويسته `SSH-2.0-ROSSSH`.
    if (b.contains('rosssh') || b.contains('mikrotik') || b.contains('routeros')) {
      return 'mikrotik';
    }
    if (b.contains('ubnt') || b.contains('ubiquiti') || b.contains('airos')) {
      return 'ubnt';
    }
    if (b.contains('mimosa')) return 'mimosa';
    // هواوي SmartAX ‏(MA56xx/MA58xx/EA58xx): خادم SSH ‏`SSH-2.0-DOPRA-1.5` (حيّاً ١٨ ديسمبر على MA5608T) — كان يُخمَّن UBNT
    // (كلّ SSH مجهول)، فبدالةٌ بـcommunity خاصّة تظهر «يوبيكويتي». وسويتشات هواوي ‏VRP تعلن `HUAWEI` لا `DOPRA`.
    if (b.contains('dopra')) return 'huawei';
    if (b.contains('ruijie') || b.contains('reyee')) return 'ruijie';
    // `dropbear` و`openssh` عامّتان تشترك فيهما أجهزةٌ كثيرة — لا تحسمان.
    return null;
  }

  /// يقرأ ما يرسله الجهاز تلقائيّاً عند الاتّصال، بلا أن يكتب شيئاً.
  ///
  /// بايتات تفاوض Telnet (‏≥ ١٢٨) تُسقَط كي يظهر النصّ نظيفاً.
  static Future<String?> readBanner(Socket socket,
      {Duration wait = const Duration(milliseconds: 500)}) async {
    try {
      final bytes = <int>[];
      final done = Completer<void>();
      final sub = socket.listen(
        (d) {
          bytes.addAll(d);
          if (bytes.length >= 256 && !done.isCompleted) done.complete();
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: false,
      );
      await done.future.timeout(wait, onTimeout: () {});
      await sub.cancel();
      if (bytes.isEmpty) return null;
      return String.fromCharCodes(
          bytes.where((b) => b == 10 || b == 13 || (b >= 32 && b < 127)));
    } catch (_) {
      return null;
    }
  }

  /// ماسح subnet /24 — يستهلك [base] كـ`192.168.1` ويفحص [start].. [end].
  /// كل IP يُفحص على [ports] بالتوازي. أوّل port يُفتح → discovered.
  /// [concurrency] عدد الـIPs المفحوصة معاً (default 30 — سريع بلا إرهاق).
  ///
  /// [onProgress] يُستدعى بعد كل IP بـ(done, total).
  /// [onFound] يُستدعى فور اكتشاف جهاز — للـstreaming UI.
  ///
  /// يرجع القائمة الكاملة عند انتهاء الـscan.
  static Future<List<ScanResult>> bulkScanSubnet({
    required String base, // "192.168.1"
    int startOctet = 1,
    int endOctet = 254,
    List<int> ports = scanPorts,
    int concurrency = 30,
    Duration timeout = const Duration(milliseconds: 800),
    void Function(int done, int total)? onProgress,
    void Function(ScanResult result)? onFound,
  }) {
    final base3 =
        base.endsWith('.') ? base.substring(0, base.length - 1) : base;
    return bulkScanIps(
      ips: [for (var i = startOctet; i <= endOctet; i++) '$base3.$i'],
      ports: ports,
      concurrency: concurrency,
      timeout: timeout,
      onProgress: onProgress,
      onFound: onFound,
    );
  }

  /// ماسح قائمة عناوين بأيّ مدى — «من – إلى» عبر أكثر من ‎/24‎ أو ‎/N‎ بحدّه (المالك ١٤ نوفمبر: «نخلي اختياري يختار رينج من
  /// الى… ما نقيده فقط بسبنت»). العامل نفسه حرفاً؛ والنتائج مرتّبة بالعنوان كاملاً لا بجزئه الأخير.
  ///
  /// [debugScan] للاختبار وحده: يستقبل القائمة بدل الشبكة.
  @visibleForTesting
  static Future<List<ScanResult>> Function(List<String> ips)? debugScan;

  static Future<List<ScanResult>> bulkScanIps({
    required List<String> ips,
    List<int> ports = scanPorts,
    int concurrency = 30,
    Duration timeout = const Duration(milliseconds: 800),
    void Function(int done, int total)? onProgress,
    void Function(ScanResult result)? onFound,
  }) async {
    final hook = debugScan;
    if (hook != null) {
      final r = await hook(ips);
      for (final x in r) {
        onFound?.call(x);
      }
      onProgress?.call(ips.length, ips.length);
      return r;
    }
    if (ips.isEmpty) return const [];
    final total = ips.length;
    var done = 0;
    final results = <ScanResult>[];
    final queue = List<String>.from(ips);

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final ip = queue.removeAt(0);
        for (final port in ports) {
          try {
            final sw = Stopwatch()..start();
            // ١٤ نوفمبر (المالك: «بحث النطاق… ماكو يشتغل عبر vpn من انقر درع»): كان Socket.connect خامّاً فيفحص شبكة الهاتف
            // نفسها والوكيل بـ«وضع VPN» — الآن [DeviceNet]: بالوضع يمرّ من ممرّ نفقه، وخارجه كما كان حرفاً.
            final socket = await DeviceNet.connect(ip, port, timeout: timeout);
            sw.stop();
            // على منفذَي الإدارة فقط: قراءةٌ قصيرة تُميّز الصانع، ولا
            // نُبطئ بقيّة المنافذ بانتظارٍ لا يفيد.
            final banner = (port == 22 || port == 23)
                ? await readBanner(socket)
                : null;
            socket.destroy();
            final guess = guessDeviceFromPort(port, banner: banner);
            final res = ScanResult(
              ip: ip,
              openPort: port,
              responseMs: sw.elapsedMilliseconds,
              guessBrand: guess.brand,
              guessProtocol: guess.protocol,
              guessApiPort: guess.apiPort,
              brandSure: guess.sure,
            );
            results.add(res);
            onFound?.call(res);
            break; // أوّل port فُتح → لا نكمل باقي الـports لهذا الـIP
          } on PipeDenied {
            // نفق شركةٍ مشترك والعنوان ليس من أجهزته ولا مشتركيه: كلّ منافذه مرفوضة — لا تُطلب واحداً واحداً
            break;
          } catch (_) {
            // continue للـport التالي
          }
        }
        done++;
        onProgress?.call(done, total);
      }
    }

    // spawn workers
    final workers = List.generate(
      concurrency.clamp(1, total),
      (_) => worker(),
    );
    await Future.wait(workers);
    // بالعنوان كاملاً (مدى عبر أكثر من ‎/24‎: ‎10.0.1.200‎ قبل ‎10.0.2.3‎).
    int key(String ip) {
      var v = 0;
      for (final p in ip.split('.')) {
        v = v * 256 + (int.tryParse(p) ?? 0);
      }
      return v;
    }

    results.sort((a, b) => key(a.ip).compareTo(key(b.ip)));
    return results;
  }

  // ══════════════════════════════════════════════════════════
  // Regions CRUD (2026-08-18)
  // المدير يقسّم أجهزته لمناطق (كرخ/رصافة/شرق…) لسرعة الفلترة.
  // Delete = يُصفّر region_id على الأجهزة (لا يحذفها).
  // ══════════════════════════════════════════════════════════

  /// GET /api/v2/admin/devices/regions
  static Future<List<DeviceRegion>> listRegions() async {
    final r = await ApiClient.dio.get<Map<String, dynamic>>(
      '/api/v2/admin/devices/regions',
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل جلب المناطق');
    }
    final data = (r.data?['data'] as List?) ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(DeviceRegion.fromJson)
        .toList();
  }

  /// POST /api/v2/admin/devices/regions
  static Future<DeviceRegion> createRegion({
    required String name,
    String? color,
    int sortOrder = 0,
  }) async {
    final r = await ApiClient.dio.post<Map<String, dynamic>>(
      '/api/v2/admin/devices/regions',
      data: {
        'name': name,
        if (color != null) 'color': color,
        'sort_order': sortOrder,
      },
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل الإضافة');
    }
    DeviceEvents.bump();
    return DeviceRegion.fromJson(r.data!['data'] as Map<String, dynamic>);
  }

  /// PUT /api/v2/admin/devices/regions/:id
  static Future<DeviceRegion> updateRegion(
    int id, {
    required String name,
    String? color,
    int sortOrder = 0,
  }) async {
    final r = await ApiClient.dio.put<Map<String, dynamic>>(
      '/api/v2/admin/devices/regions/$id',
      data: {
        'name': name,
        if (color != null) 'color': color,
        'sort_order': sortOrder,
      },
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل التعديل');
    }
    DeviceEvents.bump();
    return DeviceRegion.fromJson(r.data!['data'] as Map<String, dynamic>);
  }

  /// DELETE /api/v2/admin/devices/regions/:id
  /// يرجع عدد الأجهزة التي أُلغيَ ربطها بالمنطقة (region_id=NULL).
  static Future<int> deleteRegion(int id) async {
    final r = await ApiClient.dio.delete<Map<String, dynamic>>(
      '/api/v2/admin/devices/regions/$id',
    );
    if (r.data?['success'] != true) {
      throw Exception(r.data?['message'] ?? 'فشل الحذف');
    }
    DeviceEvents.bump();
    final n = r.data?['devices_unassigned'];
    return (n is int) ? n : int.tryParse('$n') ?? 0;
  }
}
