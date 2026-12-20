import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../core/net/device_net.dart';
import '../core/util/dev_log.dart';
import '../models/radio_band.dart';

import 'mikrotik_binary_api.dart';
import 'mikrotik_snmp.dart';
import 'routeros_channel.dart';

/// Mikrotik high-level API — يستعمل Binary API (port 8728 افتراضي).
/// يجلب system/resource + interfaces + ppp active بالتوازي.
class MikrotikApi {
  /// جلب صورة كاملة عن حالة الراوتر عبر Binary API.
  /// **يعمل مع RouterOS 6.43+** (login sentence بسيط).
  /// **Progressive fetch**:
  /// - `onPartialReady` (اختياري): يُستدعى بعد Tier 1 (system + interfaces
  ///   + health + ethernet monitor) — ~400-600ms. UI يعرض CPU/RAM/interfaces فوراً.
  /// - القيمة النهائيّة (returned Future): بعد Tier 2 (wireless + registration
  ///   + hostname enrichment) — ~1.5-3s حسب حجم الجدول.
  ///
  /// **الفائدة**: بدل انتظار كل شي ~3s ثمّ عرض دفعة واحدة، الآن:
  ///   t=0: skeleton
  ///   t=500ms: CPU/RAM/interfaces (partial)
  ///   t=2s: wireless + clients (complete)

  /// الاختبارات واللقطات: يُرجع إحصاءاتٍ جاهزة بدل جلسة RouterOS حقيقيّة (لا جهاز في بيئة الاختبار).
  @visibleForTesting
  static Future<MikrotikStats> Function()? debugFetch;

  static Future<MikrotikStats> fetchStats({
    required String ip,
    required int port, // 8728 (api) أو 8729 (api-ssl)
    required String user,
    required String pass,
    Duration timeout = const Duration(seconds: 6),
    void Function(MikrotikStats partial)? onPartialReady,

    /// يقف عند الطبقة الأولى: موارد النظام والصحّة والمنافذ.
    ///
    /// 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «جهاز واحد فقط ظهر معلومات، البقيّة تكتب
    /// يقيس». والسبب أنّ البطاقة المطويّة تحتاج **ثلاثة أرقام** (معالج
    /// · ذاكرة · حرارة) وتدفع ثمن الجلسة كاملةً: جدول اللاسلكيّ، ثمّ
    /// جدول التسجيل، ثمّ صيغةٌ ثانية، ثمّ جلسة SSH — نحو خمس عشرة
    /// ثانية لجهازٍ تُقرأ منه ثلاثة أرقام تصل في أقلّ من ثانيتين.
    ///
    /// وبستّ خانات فقط، كلّ جلسةٍ طويلة تحجب خمس بطاقات.
    ///
    /// ⚠️ ولا يُستعمل حيث تُعرض التفاصيل: اللوحة المفردة والبطاقة
    /// المفتوحة تحتاجان العملاء والمنافذ فعلاً.
    bool vitalsOnly = false,
  }) async {
    final fake = debugFetch;
    if (fake != null) {
      final s = await fake();
      onPartialReady?.call(s);
      return s;
    }
    final ch = BinaryRouterOsChannel(
        MikrotikBinaryClient(host: ip, port: port, user: user, pass: pass, timeout: timeout));
    try {
      await ch.open();
      return await _collect(ch, ip: ip, user: user, pass: pass, vitalsOnly: vitalsOnly, onPartialReady: onPartialReady);
    } on MikrotikBinaryException {
      rethrow;
    } catch (e) {
      if (kDebugMode) debugPrint('❌ MikrotikApi: $e');
      throw MikrotikException(_translateSocketError(e));
    } finally {
      await ch.close();
    }
  }

  /// الطريق الذي نجح لكلّ جهاز (عنوان · بروتوكول · منفذ) — فلا يُدفع ثمن منفذٍ مقفول في كلّ نبضة. بعد ٢٠ دقيقة
  /// يعود الترتيب الأصليّ: قد يُفتح الـAPI لاحقاً وهو الأسرع.
  static final Map<String, ({String route, DateTime at})> _routeMemo = {};
  static const _routeTtl = Duration(minutes: 20);

  @visibleForTesting
  static void resetRoutesForTest() => _routeMemo.clear();

  /// هدوء قراءة المعالج على طريقٍ مصافحته ثقيلة ([QuietCpuChannel]) — ثانيةٌ ونصف: تُغطّي ثانية `cpu-load` كاملةً بعد آخر أمر.
  @visibleForTesting
  static Duration quietCpuDelay = const Duration(milliseconds: 1500);

  /// فاتح القنوات وفاحص المنافذ — يُستبدلان في الاختبار.
  @visibleForTesting
  static RouterOsChannel Function(String route, String ip, int port, String user, String pass, Duration timeout)
      channelFactory = _defaultChannel;
  @visibleForTesting
  static Future<bool> Function(String ip, int port) portProbe = _probePort;

  static RouterOsChannel _defaultChannel(
          String route, String ip, int port, String user, String pass, Duration timeout) =>
      switch (route) {
        'rest-https' => RestRouterOsChannel(host: ip, port: port, https: true, user: user, pass: pass, timeout: timeout),
        'rest-http' => RestRouterOsChannel(host: ip, port: port, https: false, user: user, pass: pass, timeout: timeout),
        'ssh' => SshRouterOsChannel(host: ip, port: port, user: user, pass: pass, timeout: timeout),
        _ => BinaryRouterOsChannel(
            MikrotikBinaryClient(host: ip, port: port, user: user, pass: pass, timeout: timeout)),
      };

  static Future<bool> _probePort(String ip, int port) async {
    try {
      final s = await DeviceNet.connect(ip, port, timeout: const Duration(milliseconds: 2500));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ترتيب الطرق. منفذٌ 443/80 مسجَّلٌ للـAPI يعني الويب؛ وما سواه منفذ الـAPI الثنائيّ (جهازٌ نقل الـAPI إلى 8080).
  @visibleForTesting
  static List<({String route, int port})> routeOrder({String? protocol, int? apiPort}) {
    const restS = (route: 'rest-https', port: 443);
    const restP = (route: 'rest-http', port: 80);
    if (protocol == 'ssh') {
      return [(route: 'ssh', port: apiPort ?? 22), (route: 'api', port: 8728), restS, restP];
    }
    return switch (apiPort) {
      443 => [restS, (route: 'api', port: 8728), restP, (route: 'ssh', port: 22)],
      80 => [restP, (route: 'api', port: 8728), restS, (route: 'ssh', port: 22)],
      _ => [(route: 'api', port: apiPort ?? 8728), restS, restP, (route: 'ssh', port: 22)],
    };
  }

  /// منافذ بديلة لفحص «حيّ؟» حين يرفض الجهازُ منفذَه المسجَّل (أقفل الـAPI): بقيّة طرق القراءة ([routeOrder]) بلا
  /// المنفذ 80 — شبكات الموبايل تقبل الاتّصال عليه لأيّ عنوان (وسيطٌ شفّاف؛ ٣٠ أكتوبر: 192.0.2.1:80 «اتّصل» بـ23ms).
  ///
  /// ٣٠ أكتوبر — المالك («اكو اجهزه جاي تظهر هيج الرقم خطا»): جهازٌ أقفل الـAPI (8728) وفتح SSH كان يُعرض
  /// «فقدان الحزم 100%» ومفصولاً، واللوحة تحته تقرؤه حيّاً عبر SSH.
  static List<int> fallbackPorts({String? protocol, int? apiPort}) {
    final out = <int>[];
    for (final r in routeOrder(protocol: protocol, apiPort: apiPort).skip(1)) {
      if (r.port > 0 && r.port != 80 && !out.contains(r.port)) out.add(r.port);
    }
    return out;
  }

  /// قيمة فولتيّة من `/system/health` ⇒ فولت، أو null إن لم تُعقل.
  ///
  /// RouterOS 6 يحفظ الفولتيّة بأعشار الفولت: سكربته (`[/system health get]` — طريق SSH) يُرجعها عدداً صحيحاً
  /// («239» = 23.9V، و«50» = 5.0V)، وبعض إصداراته القديمة كذلك عبر الـAPI. ولا يُغذّى RouterBOARD بأكثر من ~57V،
  /// فما فوق 60 أعشارٌ حتماً. ٣٠ أكتوبر — BaseBox 5 بـ6.34.3 ظهر «239.0 V» بالأحمر.
  @visibleForTesting
  static double? healthVolts(String raw, {bool decivoltInts = false}) {
    final s = raw.trim();
    final v = double.tryParse(s.replaceAll(RegExp(r'[^\d.-]'), ''));
    if (v == null || v <= 0) return null;
    final volts = (decivoltInts && RegExp(r'^\d+$').hasMatch(s)) || v > 60 ? v / 10 : v;
    return volts <= 60 ? volts : null;
  }

  /// قراءة جهازٍ بكلّ الطرق — ما تستعمله اللوحة والنظرة العامّة.
  ///
  /// - `snmp` ⇒ SNMP وحده بالـcommunity ([MikrotikSnmp]).
  /// - `ssh` ⇒ SSH (منفذه) ثمّ الـAPI ثمّ الويب.
  /// - `api`/فارغ ⇒ الـAPI ثمّ الويب (HTTPS ثمّ HTTP) ثمّ SSH.
  ///
  /// يُنتقل للتالي حين **لا يوصَل** للطريق (مرفوض · مهلة · لا REST في RouterOS 6) — لا حين تُرفض كلمة المرور. ومنافذ
  /// البدائل تُفحص معاً (٢٫٥ ث) فلا ينتظر جهازٌ مطفأ مهلةَ كلّ طريقٍ على حدة.
  static Future<MikrotikStats> fetchStatsFor({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 6),
    void Function(MikrotikStats partial)? onPartialReady,
    bool vitalsOnly = false,

    /// مع [vitalsOnly]: «معدّل CCQ» للسكتر أيضاً (أمران صغيران — [MikrotikStats.lightSectorCcq]).
    bool sectorCcq = false,

    /// مع [sectorCcq]: قناة **كلّ** راديو مفعّل لا نقاط الوصول وحدها (المحطّة لا تُعرف قناتها إلّا من monitor) — لشاشة
    /// «تشابك التردّدات» ([MikrotikStats.lightRadios])؛ التسخين لا يطلبه.
    bool allRadios = false,
  }) async {
    final fake = debugFetch;
    if (fake != null) {
      final s = await fake();
      onPartialReady?.call(s);
      return s;
    }
    if (protocol == 'snmp') {
      final community = (creds['community'] ?? creds['pass'] ?? '').toString();
      if (community.isEmpty) throw MikrotikException('لم تُحفظ الـcommunity لهذا الجهاز');
      return MikrotikSnmp.fetch(
          host: ip,
          port: apiPort ?? 161,
          community: community,
          vitalsOnly: vitalsOnly,
          sectorCcq: sectorCcq,
          allRadios: allRadios,
          onPartialReady: onPartialReady);
    }
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) throw MikrotikException('لم يتم إعداد بيانات الدخول للجهاز');

    return _routed(
      ip: ip,
      protocol: protocol,
      apiPort: apiPort,
      user: user,
      pass: pass,
      timeout: timeout,
      body: (ch) => _collect(ch,
          ip: ip,
          user: user,
          pass: pass,
          vitalsOnly: vitalsOnly,
          sectorCcq: sectorCcq,
          allRadios: allRadios,
          onPartialReady: onPartialReady),
    );
  }

  /// إعادة التشغيل بطريق القراءة نفسه (API · الويب · SSH). SNMP قراءةٌ فقط.
  ///
  /// الجهاز يقطع الاتّصال فور تنفيذ الأمر — انقطاعٌ أو مهلةٌ بعد الإرسال نجاحٌ (كما في [rebootDevice]).
  static Future<void> rebootFor({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
  }) async {
    if (protocol == 'snmp') throw MikrotikException('إعادة التشغيل تحتاج API أو SSH — SNMP للقراءة فقط');
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) throw MikrotikException('لم يتم إعداد بيانات الدخول للجهاز');
    await _routed<void>(
      ip: ip,
      protocol: protocol,
      apiPort: apiPort,
      user: user,
      pass: pass,
      timeout: const Duration(seconds: 6),
      body: (ch) async {
        try {
          await ch.query(['/system/reboot']);
        } catch (e) {
          final m = e.toString().toLowerCase();
          if (e is SocketException ||
              e is TimeoutException ||
              m.contains('closed') ||
              m.contains('timeout') ||
              m.contains('reset') ||
              m.contains('reboot')) {
            return;
          }
          rethrow;
        }
      },
    );
  }

  /// اسم اللوحة وحده (كشف الطراز) — بالطرق نفسها، وبعمودٍ واحد.
  static Future<String?> boardNameFor({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
  }) async {
    if (protocol == 'snmp') {
      final community = (creds['community'] ?? creds['pass'] ?? '').toString();
      if (community.isEmpty) return null;
      final s = await MikrotikSnmp.fetch(host: ip, port: apiPort ?? 161, community: community, vitalsOnly: true);
      return s.boardName.isEmpty ? null : s.boardName;
    }
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) return null;
    return _routed(
      ip: ip,
      protocol: protocol,
      apiPort: apiPort,
      user: user,
      pass: pass,
      timeout: const Duration(seconds: 5),
      body: (ch) async {
        // `.proplist` يقصر الحمولة على العمود المطلوب وحده.
        final rows = await ch.query(['/system/resource/print', '=.proplist=board-name']);
        final v = rows.isEmpty ? null : rows.first['board-name'];
        return (v == null || v.isEmpty) ? null : v;
      },
    );
  }

  /// اسم الجهاز (`/system/identity`) وطرازه (`board-name`) بجلسةٍ واحدة — «الاسم من الجهاز» في «اكتشاف الأجهزة» (١٣ ديسمبر
  /// ٢٠٢٦، المالك: «التلقائي ياخذ اسم الجهاز device name»). بطريق اللوحة نفسه: API ثمّ الويب ثمّ SSH (`identity` قائمةٌ مفردة ⇒
  /// `get` بلا رقم في سكربت SSH). كلمة سرٍّ خاطئة ⇒ [MikrotikBinaryException] برمز `auth` (لا يُجرَّب طريقٌ آخر بها).
  static Future<({String? name, String? board})> identityFor({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    String? text(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) return (name: null, board: null);
    return _routed(
      ip: ip,
      protocol: protocol,
      apiPort: apiPort,
      user: user,
      pass: pass,
      timeout: timeout,
      body: (ch) async {
        final id = await ch.query(['/system/identity/print']);
        String? board;
        try {
          final rows = await ch.query(['/system/resource/print', '=.proplist=board-name']);
          board = rows.isEmpty ? null : rows.first['board-name'];
        } catch (_) {/* الاسم يكفي */}
        return (name: text(id.isEmpty ? null : id.first['name']), board: text(board));
      },
    );
  }

  static Future<T> _routed<T>({
    required String ip,
    String? protocol,
    int? apiPort,
    required String user,
    required String pass,
    required Duration timeout,
    required Future<T> Function(RouterOsChannel ch) body,
  }) async {
    final routes = routeOrder(protocol: protocol, apiPort: apiPort);
    final key = '$ip|${protocol ?? ''}|${apiPort ?? ''}';
    final memo = _routeMemo[key];
    if (memo != null && DateTime.now().difference(memo.at) < _routeTtl) {
      final i = routes.indexWhere((r) => r.route == memo.route);
      if (i > 0) routes.insert(0, routes.removeAt(i));
    }
    Future<T> via(({String route, int port}) r) async {
      final v = await _viaRoute(r, ip, user, pass, timeout, body);
      _routeMemo[key] = (route: r.route, at: DateTime.now());
      return v;
    }

    Object cause;
    try {
      return await via(routes.first);
    } on _RouteUnavailable catch (e) {
      cause = e.cause;
    }
    final rest = routes.skip(1).toList();
    final open = await Future.wait(rest.map((r) => portProbe(ip, r.port)));
    for (var j = 0; j < rest.length; j++) {
      if (!open[j]) continue;
      try {
        return await via(rest[j]);
      } on _RouteUnavailable {/* التالي */}
    }
    _routeMemo.remove(key);
    // المضيف حيٌّ ومنافذه مقفولة ⇒ قل أيّها يُفتح؛ لا ردّ إطلاقاً ⇒ رسالة الشبكة وحدها.
    final refused = cause.toString().contains('refused') || open.any((o) => o);
    throw MikrotikException(refused
        ? 'تعذّر الوصول عبر API والويب وSSH — فعّل إحداها على الجهاز (IP ← Services) أو اختر SNMP'
        : _translateSocketError(cause));
  }

  static Future<T> _viaRoute<T>(
    ({String route, int port}) r,
    String ip,
    String user,
    String pass,
    Duration timeout,
    Future<T> Function(RouterOsChannel ch) body,
  ) async {
    final ch = channelFactory(r.route, ip, r.port, user, pass, timeout);
    try {
      try {
        await ch.open();
      } on MikrotikBinaryException catch (e) {
        // كلمة مرورٍ خاطئة لا يُصلحها طريقٌ آخر بالحساب نفسه. أمّا «not enough permissions» فسياسة مجموعةٍ تمنع
        // هذا الطريق وحده (api مثلاً) وقد تسمح بغيره.
        if (e.code == 'auth' && !e.message.contains('permission')) rethrow;
        throw _RouteUnavailable(e);
      } catch (e) {
        throw _RouteUnavailable(e);
      }
      return await body(ch);
    } on _RouteUnavailable {
      rethrow;
    } on MikrotikBinaryException {
      rethrow;
    } catch (e) {
      throw MikrotikException(_translateSocketError(e));
    } finally {
      await ch.close();
    }
  }

  /// قناةٌ **تبقى مفتوحة** بطريق القراءة نفسه (API ثمّ الويب ثمّ SSH، والطريق الناجح محفوظ) — لجلسةٍ معمَّرة («وضع التوزيع»،
  /// ٢٩ نوفمبر): نبضةٌ كلّ بضع ثوانٍ على اتّصالٍ واحد بدل دخولٍ جديد لكلّ قراءة. المستدعي يغلقها. SNMP قراءة أعمدةٍ لا أوامر.
  static Future<RouterOsChannel> openChannelFor({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (protocol == 'snmp') throw MikrotikException('هذا الوضع يحتاج API أو الويب أو SSH — SNMP للقراءة العامّة فقط');
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) throw MikrotikException('لم يتم إعداد بيانات الدخول للجهاز');
    final routes = routeOrder(protocol: protocol, apiPort: apiPort);
    final key = '$ip|${protocol ?? ''}|${apiPort ?? ''}';
    final memo = _routeMemo[key];
    if (memo != null && DateTime.now().difference(memo.at) < _routeTtl) {
      final i = routes.indexWhere((r) => r.route == memo.route);
      if (i > 0) routes.insert(0, routes.removeAt(i));
    }
    Future<RouterOsChannel> via(({String route, int port}) r) async {
      final ch = channelFactory(r.route, ip, r.port, user, pass, timeout);
      try {
        await ch.open();
      } on MikrotikBinaryException catch (e) {
        await ch.close();
        if (e.code == 'auth' && !e.message.contains('permission')) rethrow;
        throw _RouteUnavailable(e);
      } catch (e) {
        await ch.close();
        throw _RouteUnavailable(e);
      }
      _routeMemo[key] = (route: r.route, at: DateTime.now());
      return ch;
    }

    Object cause;
    try {
      return await via(routes.first);
    } on _RouteUnavailable catch (e) {
      cause = e.cause;
    }
    final rest = routes.skip(1).toList();
    final open = await Future.wait(rest.map((r) => portProbe(ip, r.port)));
    for (var j = 0; j < rest.length; j++) {
      if (!open[j]) continue;
      try {
        return await via(rest[j]);
      } on _RouteUnavailable {/* التالي */}
    }
    _routeMemo.remove(key);
    final refused = cause.toString().contains('refused') || open.any((o) => o);
    throw MikrotikException(refused
        ? 'تعذّر الوصول عبر API والويب وSSH — فعّل إحداها على الجهاز (IP ← Services)'
        : _translateSocketError(cause));
  }

  /// آخر جلسة SSH احتياطيّة لجدول التسجيل لكلّ عنوان — [sshClientsFallbackEvery] بينها على الأقلّ.
  static final Map<String, DateTime> _sshClientsFallbackAt = {};

  @visibleForTesting
  static Duration sshClientsFallbackEvery = const Duration(minutes: 10);

  @visibleForTesting
  static void resetSshFallbackForTest() => _sshClientsFallbackAt.clear();

  /// جلسة SSH الاحتياطيّة لجدول التسجيل (عنوان، مستخدم، كلمة) — تُستبدل في الاختبار لتُعدّ مرّاتها.
  @visibleForTesting
  static Future<List<Map<String, String>>> Function(String ip, String user, String pass) sshClients = _fetchClientsViaSsh;

  /// ردّ `print =count-only=` ⇒ العدد: الـAPI والسكربت يُرجعان صفّاً واحداً `{ret: N}`، والويب (REST) صفوفاً تُعدّ.
  @visibleForTesting
  static int countOf(List<Map<String, String>> rows) {
    if (rows.length == 1 && rows.first.length == 1 && rows.first.containsKey('ret')) {
      return int.tryParse(rows.first['ret']!.trim()) ?? 0;
    }
    return rows.length;
  }

  /// بقيّة الجلسة بعد الدخول — مشتركةٌ بين الـAPI والويب وSSH (كلّها تُرجع صفوف الـAPI نفسها، راجع
  /// [RouterOsChannel]). جلسة SSH الاحتياطيّة لجدول التسجيل للـAPI الثنائيّ وحده (نادرة — مرّةً كلّ ١٠ دقائق).
  static Future<MikrotikStats> _collect(
    RouterOsChannel ch, {
    required String ip,
    required String user,
    required String pass,
    required bool vitalsOnly,
    bool sectorCcq = false,
    bool allRadios = false,
    void Function(MikrotikStats partial)? onPartialReady,
  }) async {
    // ═══════ TIER 1 (fast — عرض جزئي) ═══════
    // system/resource + interface/print + health + ethernet/monitor
    // هذي الأساسيّات: CPU/RAM/uptime/temp + قائمة الـinterfaces
    final resourceRows = await ch.query(['/system/resource/print']);
    final interfaceRows = await ch.query(['/interface/print']);
    List<Map<String, String>> healthRows = const [];
    try {
      healthRows = await ch.query(['/system/health/print']);
      // Debug: طباعة كل صفوف health لنعرف بأي أسماء fields يستعمل الراوتر
      // (CCR2116 مثلاً قد يستعمل psu1-voltage/psu2-voltage بدل voltage)
      if (kDebugMode && healthRows.isNotEmpty) {
        DevLog.trace(
            () => '🔵 [mikrotik health] rows count=${healthRows.length}');
        for (final r in healthRows) {
          debugPrint('   $r');
        }
      }
    } catch (_) {}
    // ٩ نوفمبر (التحقيق R1a): جلسات PPP تُعدّ ولا تُسرد — راوتر PPPoE بمئات الجلسات كان يُرسل كلّ حقولها في كلّ قراءة (وعبر
    // SSH سكربتاً يطبع كلّ حقلٍ لكلّ صفّ). `count-only` يُرجع العدد وحده؛ وإن لم يقبله الطريق/الإصدار ⇒ القائمة بعمودٍ واحد.
    var pppCount = 0;
    try {
      pppCount = countOf(await ch.query(['/ppp/active/print', '=count-only=']));
    } catch (e) {
      final m = e.toString();
      if (!m.contains('no such command') && !m.contains('no such item')) {
        try {
          pppCount = (await ch.query(['/ppp/active/print', '=.proplist=.id'])).length;
        } catch (_) {}
      }
    }

    // اجلب سرعة الـport الفعليّة (Tier 1 — قبل الـpartial callback)
    final Map<String, Map<String, String>> ethMonitorByName = {};
    final etherNames = interfaceRows
        .where((r) {
          final t = r['type'] ?? '';
          final n = r['name'] ?? '';
          return n.isNotEmpty && (t == 'ether' || t == 'sfp');
        })
        .map((r) => r['name']!)
        .toList();
    if (etherNames.isNotEmpty) {
      try {
        // request واحد مع كل الـinterfaces — RouterOS يرجع !re per interface
        final monResult = await ch.query([
          '/interface/ethernet/monitor',
          '=numbers=${etherNames.join(",")}',
          '=once=',
        ]);
        // كل row يحمل اسم الـinterface؛ لو ما موجود نستعمل الترتيب.
        for (int i = 0; i < monResult.length; i++) {
          final r = monResult[i];
          final key =
              r['name'] ?? (i < etherNames.length ? etherNames[i] : '');
          if (key.isNotEmpty) ethMonitorByName[key] = r;
        }
      } catch (_) {
        // fallback: لو RouterOS الإصدار ما يقبل قائمة، رجعنا للـloop
        // (سابقاً كان كل جهاز على حدة، بطيء لكن يشتغل)
        for (final name in etherNames) {
          try {
            final r = await ch.query([
              '/interface/ethernet/monitor',
              '=numbers=$name',
              '=once=',
            ]);
            if (r.isNotEmpty) ethMonitorByName[name] = r.first;
          } catch (_) {}
        }
      }
    }

    // أعضاء البريدجات — للّوحة المفصّلة وحدها (قسم البريدجات): جدولٌ صغير بطلبٍ واحد،
    // ولا يُطلب إلّا إن وُجد بريدج، ولا في الوضع الخفيف (بطاقات القائمة لا تعرض الأعضاء).
    final bridgePorts = <String, List<String>>{};
    if (!vitalsOnly && interfaceRows.any((r) => r['type'] == 'bridge')) {
      try {
        final rows = await ch.query([
          '/interface/bridge/port/print',
          '=.proplist=interface,bridge,disabled',
        ]);
        bridgePorts.addAll(parseBridgePorts(rows));
      } catch (_) {
        // صلاحيّة ناقصة أو إصدارٌ قديم — يبقى القسم بلا أعضاء، والترافيك يُعرض كما هو.
      }
    }

    if (resourceRows.isEmpty) {
      throw MikrotikBinaryException(
          'لم يرجع الراوتر معلومات system/resource');
    }
    final resource = resourceRows.first;

    // Health parsing — RouterOS v7 يرجع list of {name, value, type}
    // مثال CCR2116:
    //   cpu-temperature: 38 C
    //   sfp-temperature: 27 C
    //   switch-temperature: 29 C
    //   board-temperature1: 29 C
    //   fan1-speed: 4185 RPM (× 4)
    //   psu1-state: ok / psu2-state: fail (dual PSU)
    // مثال CCR1009:
    //   voltage: 24V (single value، بلا فانات)
    int? healthTemp;
    double? healthVoltage;
    // سكربت RouterOS 6 (SSH) يُرجع الفولتيّة أعشاراً بعددٍ صحيح — [healthVolts].
    final decivoltInts = ch.via == 'SSH' && (resource['version'] ?? '').trim().startsWith('6.');
    double? healthCurrent;
    double? healthWatts;
    final fans = <MikrotikHealthItem>[];
    final psus = <MikrotikHealthItem>[];
    final extraTemps = <MikrotikHealthItem>[];

    for (final h in healthRows) {
      final name = (h['name'] ?? '').toLowerCase();
      final valueStr = h['value'] ?? '';
      if (name.isEmpty) continue;

      if (name.contains('temp')) {
        // كل الحرارات → extraTemps، الأولى (أو cpu) → healthTemp
        final v =
            double.tryParse(valueStr.replaceAll(RegExp(r'[^\d.-]'), ''));
        if (v != null) {
          extraTemps.add(MikrotikHealthItem(
            name: name,
            valueStr: valueStr,
            intValue: v.round(),
          ));
          if (healthTemp == null || name.contains('cpu')) {
            healthTemp = v.round();
          }
        }
      } else if (name.contains('voltage') || name == 'v') {
        // ٢٧ أكتوبر (المالك: «فولتيه بهواي اجهزه مثل هذا مايكروتيك ميقراها»): netPower 16P يُرجع psu1-voltage 25.3
        // وpsu2-voltage 0 (مدخلٌ غير موصول) — وكان الأخير يغلب فتظهر «0.0 V غير طبيعيّة». الفولتيّة = المزوّد العامل
        // (الأعلى)، وصفرٌ وحده = لا قراءة.
        final v = healthVolts(valueStr, decivoltInts: decivoltInts);
        if (v != null && v > (healthVoltage ?? 0)) healthVoltage = v;
      } else if (name.contains('current')) {
        final a = double.tryParse(valueStr.replaceAll(RegExp(r'[^\d.-]'), ''));
        if (a != null && a > 0) healthCurrent = (healthCurrent ?? 0) + a;
      } else if (name.contains('consumption')) {
        // poe-out-consumption (W) — ما تسحبه أجهزة الـPoE من السويج.
        final w = double.tryParse(valueStr.replaceAll(RegExp(r'[^\d.-]'), ''));
        if (w != null && w >= 0) healthWatts = (healthWatts ?? 0) + w;
      } else if (name.startsWith('fan') && name.contains('speed')) {
        // fan1-speed, fan2-speed, ...
        final rpm = int.tryParse(valueStr.replaceAll(RegExp(r'[^\d]'), ''));
        if (rpm != null && rpm > 0) {
          fans.add(MikrotikHealthItem(
            name: name.replaceAll('-speed', ''),
            valueStr: '$rpm RPM',
            intValue: rpm,
          ));
        }
      } else if (name.startsWith('psu') && name.endsWith('-state')) {
        // psu1-state, psu2-state
        final v = valueStr.toLowerCase().trim();
        psus.add(MikrotikHealthItem(
          name: name.replaceAll('-state', ''),
          valueStr: valueStr,
          isOk: v == 'ok',
        ));
      }
    }
    // fallback: بعض الإصدارات ترجع flat في نفس row واحد بأسماء متعدّدة
    // (temperature, board-temperature, cpu-temperature، voltage,
    // input-voltage, board-voltage, psu-voltage، إلخ)
    if (healthRows.length == 1) {
      final r = healthRows.first;
      healthTemp ??= _asInt(
        (r['temperature'] ?? r['board-temperature'] ?? r['cpu-temperature'])
            ?.replaceAll(RegExp(r'[^\d-]'), ''),
      );
      for (final vKey in const [
        'voltage',
        'input-voltage',
        'board-voltage',
        'psu-voltage',
        'psu1-voltage',
        'power-supply-1-voltage',
      ]) {
        if (healthVoltage == null && r[vKey] != null) {
          final v = healthVolts(r[vKey]!, decivoltInts: decivoltInts);
          if (v != null) {
            healthVoltage = v;
            break;
          }
        }
      }
    }
    // fallback نهائي: system/resource قد يحوي cpu-temperature
    healthTemp ??= _asInt(resource['cpu-temperature']);
    if (healthTemp == 0) healthTemp = null;

    // المعالج (١٤ ديسمبر): `cpu-load` يروي آخر ثانية، و`/system/resource` أوّل أوامرنا بعد الدخول — فعلى طريقٍ مصافحته ثقيلة
    // (SSH، الويب بـHTTPS) يروي مصافحتنا. آخر أوامر الطبقة الأولى إذن: قراءته بعد ثانيةٍ هادئة؛ وإن تعذّرت ⇒ «—» لا رقم المصافحة.
    // الـAPI الثنائيّ دخوله رخيص فيبقى كما كان (والموديلات نفسها بالـAPI 12٪ وبـSSH 25٪ من بيانات الخادم).
    var cpuLoad = _asInt(resource['cpu-load']);
    var cpuKnown = true;
    if (ch is QuietCpuChannel && ch.heavyHandshake) {
      int? quiet;
      try {
        quiet = await ch.quietCpuLoad(quietCpuDelay);
      } catch (_) {}
      if (quiet != null) {
        cpuLoad = quiet;
      } else {
        cpuKnown = false;
      }
    }

    // ═══ بناء Tier 1 partial (بدون wireless بعد) ═══
    final tier1 = MikrotikStats(
      cpuLoad: cpuLoad,
      cpuKnown: cpuKnown,
      memUsedPercent: _calcMemUsed(resource),
      memTotalBytes: _asInt(resource['total-memory']),
      memFreeBytes: _asInt(resource['free-memory']),
      uptime: resource['uptime'] ?? '',
      version: resource['version'] ?? '',
      boardName: resource['board-name'] ?? '',
      architectureName: resource['architecture-name'] ?? '',
      cpuCount: _asInt(resource['cpu-count']),
      cpuFrequencyMhz: _asInt(resource['cpu-frequency']),
      temperature: healthTemp,
      voltage: healthVoltage,
      currentAmps: healthCurrent,
      powerWatts: healthWatts,
      fans: fans,
      psus: psus,
      extraTemps: extraTemps,
      interfaces: interfaceRows.map((row) {
        final name = row['name'] ?? '';
        final monitor = ethMonitorByName[name];
        return MikrotikInterface.fromApiMap(row, monitor: monitor);
      }).toList(),
      pppActiveCount: pppCount,
      wirelessInterfaces: const [], // Tier 2 يملؤها
      wirelessClients: const [],
      bridgePorts: bridgePorts,
      via: ch.via,
      // الطبقة الأولى بلا جدول التسجيل — فراغ العملاء هنا «لم يُقرأ بعد» لا «لا أحد».
      clientsRead: false,
    );

    // ⚡ يُطلق callback الآن — UI يعرض CPU/RAM/interfaces فوراً
    if (onPartialReady != null) {
      try {
        onPartialReady(tier1);
      } catch (_) {}
    }

    // في الوضع الخفيف نكتفي بالطبقة الأولى — راجع [vitalsOnly].
    // ١٥ ديسمبر: ومعها «معدّل CCQ» للسكتر لمن يطلبه (الجدول والبطاقات) — أمران صغيران، لا جدول التسجيل ولا SSH.
    // ٢٠ ديسمبر: ومن الأمرين نفسيهما عدد المشتركين (صفّ قائمة الأجهزة وفرزها) — بلا أمرٍ جديد.
    if (vitalsOnly && sectorCcq) {
      final ls = await _lightSector(ch, allRadios: allRadios);
      return tier1.copyWith(
          lightSectorCcq: ls.ccq, lightSectorClients: ls.clients, lightRadios: ls.radios, lightRadiosPartial: ls.partial);
    }
    if (vitalsOnly) return tier1;

    // ═══════ TIER 2 (تفاصيل — wireless + enrichment) ═══════
    // 2026-08-18: أجهزة Mikrotik تستعمل حزم wireless مختلفة حسب النوع:
    //   - `/interface/wireless/print` — airMax/802.11 القديم (RouterOS 6)
    //   - `/interface/w60g/print` — 60 GHz (LHG 60G, wAP 60G, cAP 60G)
    //   - `/interface/wifi/print` — RouterOS 7 wifi (WiFi 6 / AX)
    //   - `/interface/wifiwave2/print` — legacy wifiwave2 (7.1-7.6)
    // نجرّب الأربعة، ونجمع النتائج (LHG 60G مثلاً لا يستجيب للأوّل بل للثاني).
    final List<Map<String, String>> wirelessRows = [];
    final List<Map<String, String>> wirelessClients = [];
    final w60gLinks = <MikrotikW60gLink>[];
    // ٩ نوفمبر — «ما عليه أحد الآن — كانوا N» الكاذبة: قائمة العملاء الفارغة «لا أحد» فقط حين قُرئ جدولها فعلاً. أمرٌ لا حزمة له
    // على الجهاز («no such command») ليس فشلاً؛ والمهلة وانقطاع الاتّصال وسواهما ⇒ لا نعرف ([MikrotikStats.clientsRead]).
    var clientsRead = true;
    bool absent(Object e) {
      final m = e.toString();
      return m.contains('no such command') || m.contains('no such item');
    }

    // صفوف `/interface/wireless/print` أوّل القائمة — monitor ‏«overall-tx-ccq» لها وحدها (لا w60g ولا wifi).
    var legacyCount = 0;
    try {
      final rows = await ch.query(['/interface/wireless/print']);
      wirelessRows.addAll(rows);
      legacyCount = rows.length;
    } catch (e) {
      // عادي على CCR + LHG 60G (لا حزمة) — وغيره (مهلة، انقطاع) يجعل الراديو نفسه مجهولاً
      if (!absent(e)) clientsRead = false;
    }
    try {
      final rows = await ch.query(['/interface/w60g/print']);
      // sanitize: نطابق بنية wireless (ssid/mode/frequency)
      for (final w in rows) {
        wirelessRows.add({
          'name': w['name'] ?? '',
          'ssid': w['ssid'] ?? '',
          'mode': (w['mode'] ?? 'bridge').toString(),
          'band': '60ghz',
          'frequency': w['frequency'] ?? '',
          'channel-width':
              w['channel-width']?.replaceAll(RegExp(r'[^0-9]'), '') ?? '2160',
          'tx-power': w['tx-power'] ?? '',
          'disabled': w['disabled'] ?? 'false',
          'running': w['running'] ?? 'false',
        });
      }
    } catch (e) {
      // عادي على الأجهزة الي لا تدعم 60GHz
      if (!absent(e)) clientsRead = false;
    }
    try {
      final rows = await ch.query(['/interface/wifi/print']);
      for (final w in rows) {
        wirelessRows.add({
          'name': w['name'] ?? '',
          'ssid': (w['configuration'] ?? w['ssid'] ?? '').toString(),
          'mode': (w['mode'] ?? 'ap').toString(),
          'band': (w['band'] ?? '').toString(),
          'frequency': w['frequency'] ?? '',
          'channel-width':
              w['channel-width']?.replaceAll(RegExp(r'[^0-9]'), '') ?? '',
          'tx-power': w['tx-power'] ?? '',
          'disabled': w['disabled'] ?? 'false',
          'running': w['running'] ?? 'false',
        });
      }
    } catch (e) {
      // عادي على RouterOS 6
      if (!absent(e)) clientsRead = false;
    }
    // 60 GHz — ٢٧ أكتوبر (المالك: «اصدارات اجهزه لنكات مال ٦ جي هم ماكو بالمايكروتيك»): إشارة الوصلة وسرعتها
    // ومسافتها في `/interface/w60g/monitor` وحده. جدول `/interface/w60g/station` واجهاتٌ بماك الطرف الآخر بلا
    // إشارةٍ ولا سرعة — كان يُعرض عملاءً بـ«0 dBm» — فصار عدّاً للمحطّات فقط، ولا يدخل جدول العملاء.
    final w60gRows = wirelessRows.where((w) => w['band'] == '60ghz').toList();
    if (w60gRows.isNotEmpty) {
      final stationsOf = <String, int>{};
      try {
        final st = await ch.query(['/interface/w60g/station/print']).timeout(const Duration(seconds: 6));
        for (final r in st) {
          if ((r['running'] ?? 'true').toLowerCase() != 'true') continue;
          final parent = r['parent'] ?? '';
          stationsOf[parent] = (stationsOf[parent] ?? 0) + 1;
        }
      } catch (_) {/* إصدارٌ بلا جدول محطّات — الوصلة من monitor تكفي */}
      for (final w in w60gRows) {
        final name = w['name'] ?? '';
        if (name.isEmpty || (w['disabled'] ?? '').toLowerCase() == 'true') continue;
        try {
          final r = await ch.query(['/interface/w60g/monitor', '=numbers=$name', '=once='])
              .timeout(const Duration(seconds: 6));
          if (r.isEmpty) continue;
          final link = MikrotikW60gLink.fromMonitor(name, r.first, stations: stationsOf[name] ?? 0);
          w60gLinks.add(link);
          // التردّد في الإعداد قد يكون «auto» — والفعليّ من monitor.
          if (link.frequency != null && _iOrZero(w['frequency']) == 0) w['frequency'] = '${link.frequency}';
        } catch (e) {
          // monitor مرفوض لهذا المستخدم أو انتهت مهلته — تبقى الواجهة بلا وصلة لا بأرقامٍ مخترعة، وإشارتها «لم تُقرأ» لا «سليم»
          // (المراجعة الثانية: LHG 60G وصلةٌ بلا إشارة كانت «وصلة · سليم»)
          if (!absent(e)) clientsRead = false;
        }
      }
    }
    // Clients — جدول التسجيل لراديوات wireless/wifi وحدها (Cube 60Pro ac فيه راديو 5 GHz احتياطيّ بجانب الـ60).
    // كان وجود واجهة 60 GHz يُسقط جدول الـ5 GHz، وجهاز 60 GHz وحده يطلق جلسة SSH بلا طائل كلّ قراءة.
    final hasRadio = wirelessRows.any((w) => w['band'] != '60ghz');
    // legacy wireless first (RouterOS 6 + 7-with-wireless-package).
    // wifi7 يستعمل نفس ROS-7 mikrotik: reg-table تحته
    // `/interface/wifi/registration-table/print`.
    const pickedPath = '/interface/wireless/registration-table/print';
    String? failureMsg;
    // Debug logging مفعّل دائماً لـreg-table لأن هذي الاستعلامات
    // تفشل بصمت أحياناً على RouterOS 6.4x. Log يُطبع فقط في debug build.
    if (hasRadio) {
      try {
        final regs = await ch.query([pickedPath],
            debugLog: true).timeout(const Duration(seconds: 12));
        wirelessClients.addAll(regs);
        if (kDebugMode) {
          debugPrint('🟢 [mikrotik] $pickedPath → ${regs.length} clients');
        }
      } on TimeoutException {
        failureMsg = 'timeout';
      } catch (e) {
        final msg = e.toString();
        if (msg.contains('no such command') || msg.contains('no such item')) {
          // Package غير مثبّت → جرّب wifi (RouterOS 7)
          try {
            final regs = await ch.query(
                ['/interface/wifi/registration-table/print'],
                debugLog: true).timeout(const Duration(seconds: 8));
            wirelessClients.addAll(regs);
            if (kDebugMode) {
              debugPrint(
                  '🟢 [mikrotik] wifi reg-table → ${regs.length} clients');
            }
          } catch (e2) {
            final m2 = e2.toString();
            if (!m2.contains('no such command') &&
                !m2.contains('no such item')) {
              failureMsg = m2.length > 80 ? m2.substring(0, 80) : m2;
            } else {
              // راديو بلا أيٍّ من الجدولين — لا نعرف عملاءه (لا «لا أحد»)
              clientsRead = false;
            }
          }
        } else {
          failureMsg = msg.length > 80 ? msg.substring(0, 80) : msg;
        }
      }
    }
    if (failureMsg != null) clientsRead = false;
    // ⚠️ الصيغة متعدّدة الكلمات حُذفت ٢٠٢٦-٠٩-٠٢.
    //
    // قاعدة المستخدم: «خلّ ميكروتك ثابت API، والأولويّة له، وUBNT
    // SSH». وهذه المحاولة لم تنجح **مرّةً واحدة** في سجلٍّ كامل —
    // ترد `!trap` دائماً. فهي جولة شبكةٍ مهدورة قبل كلّ سقوطٍ إلى
    // SSH، ومسارٌ ثالث يُعقّد الشيفرة بلا مقابل.
    //
    // بقي مساران لا ثلاثة: الـAPI الثنائيّ، ثمّ SSH عند فشله.
    // 2026-08-20: RouterOS 6.49.x + Binary API bug — reg-table يرجع !done
    // بـ 0 rows حتى لو Winbox يعرض عملاء. مؤكّد على BaseBox 5 / 6.49.13
    // (user admin/full، الأمر ينجح بلا !trap لكن سطر واحد !done فقط).
    // الحلّ الوحيد المضمون: SSH fallback — نفس interface الي يستعمله Winbox
    // terminal، بلا الـAPI quirks.
    // ٨ نوفمبر: علّة «الصفر» كانت في قارئنا (`!done` بعد `!trap` يُترك فتتأخّر الردود — MikrotikBinaryClient._query)،
    // فجدول التسجيل يصل الآن بصفوفه. SSH يبقى احتياطاً نادراً: مرّةً كلّ ١٠ دقائق للجهاز على الأكثر — جلسة SSH لكلّ قراءة
    // لنقطة وصولٍ بلا عملاء فعلاً تُطلق قواعد brute-force في RouterOS فتحظر عنوان المدير.
    // ٩ نوفمبر (التحقيق R1c): ولراديو شغّالٍ فعلاً وحده (disabled=false و running=true) — راوترٌ بواجهة wlan معطّلة أو غير
    // مستعملة كان يدفع جلسة SSH (حتى ٢٢ث) بلا طائل، ويقترب من قواعد brute-force.
    final liveRadio = wirelessRows.any((w) =>
        w['band'] != '60ghz' &&
        (w['disabled'] ?? '').toLowerCase() != 'true' &&
        (w['running'] ?? '').toLowerCase() == 'true');
    final sshAt = _sshClientsFallbackAt[ip];
    final sshAllowed = sshAt == null || DateTime.now().difference(sshAt) >= sshClientsFallbackEvery;
    if (wirelessClients.isEmpty && failureMsg == null && liveRadio && ch.via == 'API' && sshAllowed) {
      _sshClientsFallbackAt[ip] = DateTime.now();
      if (kDebugMode) {
        debugPrint('🔁 [mikrotik] Binary API رجع 0 — جرّب SSH fallback');
      }
      try {
        final viaSsh = await MikrotikApi.sshClients(ip, user, pass);
        if (viaSsh.isNotEmpty) {
          wirelessClients.addAll(viaSsh);
          if (kDebugMode) {
            debugPrint(
                '🟢 [mikrotik] SSH fallback → ${viaSsh.length} clients');
          }
        } else {
          if (kDebugMode) {
            debugPrint(
                'ℹ️ [mikrotik] SSH fallback رجع 0 كذلك — الـAP فعلاً بلا عملاء');
          }
        }
      } catch (e) {
        if (kDebugMode) {
          final es = e.toString();
          debugPrint(
              '⚠️ [mikrotik] SSH fallback فشل: ${es.length > 80 ? es.substring(0, 80) : es}');
        }
      }
    }
    // CAPsMAN: نضيفه فقط لو الجهاز يبدو manager — بدون هذا: كل جهاز عادي يهدر 6s على /caps-man غير الموجود.
    // مراجعة 180: راديوات الـCAP البعيدة واجهاتٌ نوعها «cap» في /interface/print (أسماؤها الافتراضيّة cap1…capN،
    // بلا «capsman» غالباً — والاسم احتياط). أجاب جدوله ⇒ [MikrotikStats.capsRead]: عملاؤها مقروءون لا «لم يُقرأ» دائم.
    final looksLikeCapsMan = interfaceRows.any((i) =>
        (i['type'] ?? '').toLowerCase() == 'cap' || (i['name'] ?? '').toLowerCase().contains('capsman'));
    var capsRead = false;
    if (looksLikeCapsMan) {
      try {
        final regs = await ch
            .query(['/caps-man/registration-table/print']).timeout(
                const Duration(seconds: 8));
        wirelessClients.addAll(regs);
        capsRead = true;
        if (kDebugMode) {
          debugPrint(
              '🟢 [mikrotik] caps-man reg-table → ${regs.length} clients');
        }
      } catch (e) {
        if (!absent(e)) clientsRead = false;
      }
    }
    if (wirelessClients.isEmpty && hasRadio && kDebugMode) {
      if (failureMsg == 'timeout') {
        debugPrint(
            '⚠️ [mikrotik] reg-table timeout — الجهاز بطيء أو overload. زد timeout عبر MikrotikApi.fetchStats(timeout: ...).');
      } else if (failureMsg != null) {
        debugPrint('⚠️ [mikrotik] reg-table فشل: $failureMsg');
      } else {
        debugPrint(
            'ℹ️ [mikrotik] reg-table رجع فارغ عبر $pickedPath — الـAP بلا عملاء متصلين حالياً.');
      }
    }

    // «معدّل CCQ» للسكتر (١٥ ديسمبر، المالك: «تضيف بالسكتر… فد شي اسمه معدل CCQ… وتشوفه شلون ينحسب»): «Overall Tx CCQ»
    // كما يحسبه الجهاز = متوسّط CCQ مشتركيه موزوناً بما يُرسَل لكلّ واحد. قيس حيّاً: BaseBox 5 ‏6.49.22 بثلاثة مشتركين
    // [55,96,97] ⇒ 74 (والموزون بالبايتات 69، والعاديّ 82.7)، وقبله بخمس ثوانٍ 97 — يتبع من ينزّل الآن.
    // واجهة بثٍّ قديمة عليها مشتركٌ وحدها؛ `.proplist` ردٌّ صغير (الطباعة الكاملة علقت عبر النفق)؛ الرفض أو المهلة ⇒ لا رقم
    // ([MikrotikStats.sectorCcq] يحسبه حينها من مشتركيها).
    // ٢٠ ديسمبر («تشابك التردّدات»): والمحطّة تُسأل الأمر نفسه لقناتها وضجيجها — تردّد إعدادها ليس قناتها (تتبع نقطتها).
    for (final w in wirelessRows.take(legacyCount)) {
      final name = w['name'] ?? '';
      if (name.isEmpty || (w['disabled'] ?? '').toLowerCase() == 'true') continue;
      final mode = w['mode'] ?? '';
      final busyAp = MikrotikWireless.apMode(mode) && wirelessClients.any((c) => c['interface'] == name);
      if (!busyAp && !mode.startsWith('station')) continue;
      try {
        // ٢٠ ديسمبر: والقناة الفعليّة والضجيج من الأمر نفسه («تشابك التردّدات») — الردّ يبقى ثلاثة حقول.
        final r = await ch
            .query(['/interface/wireless/monitor', '=numbers=$name', '=once=', '=.proplist=overall-tx-ccq,channel,noise-floor'])
            .timeout(const Duration(seconds: 4));
        final v = r.isEmpty ? null : MikrotikWireless.ccqOrNull(r.first['overall-tx-ccq']);
        if (v != null) w['overall-tx-ccq'] = '$v';
        if (r.isNotEmpty) MikrotikWireless.putMonitor(w, r.first);
      } catch (_) {/* monitor مرفوض أو بطيء — المعدّل من المشتركين */}
    }

    // hostname enrichment: DHCP lease + access-list + ARP — لأسماء العملاء اللاسلكيّين وعناوينهم وحدهم.
    // ٩ نوفمبر (التحقيق R1a): كانت تُقرأ لكلّ جهاز ولو بلا عميلٍ لاسلكيّ (سويج، راوتر توزيع)؛ وعبر SSH كلّ جدولٍ سكربتٌ يطبع
    // كلّ حقلٍ لكلّ صفّ (حتى ١٢ث للجدول، وقوائم وصول السكترات مئات الماكات). بلا عملاء ⇒ لا جدول؛ ومعهم ⇒ أعمدتها وحدها.
    final Map<String, ({String? hostname, String? ip})> dhcpMap = {};
    if (wirelessClients.isNotEmpty) {
      try {
        final leases = await ch.query(
            ['/ip/dhcp-server/lease/print', '=.proplist=mac-address,host-name,comment,active-address,address']);
        for (final l in leases) {
          final mac = (l['mac-address'] ?? '').toUpperCase();
          if (mac.isEmpty) continue;
          dhcpMap[mac] = (
            hostname: _nonEmpty(l['host-name']) ?? _nonEmpty(l['comment']),
            ip: _nonEmpty(l['active-address']) ?? _nonEmpty(l['address']),
          );
        }
      } catch (_) {}
      try {
        final acl = await ch.query(['/interface/wireless/access-list/print', '=.proplist=mac-address,comment']);
        for (final a in acl) {
          final mac = (a['mac-address'] ?? '').toUpperCase();
          final comment = _nonEmpty(a['comment']);
          if (mac.isEmpty || comment == null) continue;
          final existing = dhcpMap[mac];
          dhcpMap[mac] = (
            hostname: existing?.hostname ?? comment,
            ip: existing?.ip,
          );
        }
      } catch (_) {}
      try {
        final arp = await ch.query(['/ip/arp/print', '=.proplist=mac-address,address,comment']);
        for (final a in arp) {
          final mac = (a['mac-address'] ?? '').toUpperCase();
          final ip = _nonEmpty(a['address']);
          final comment = _nonEmpty(a['comment']);
          if (mac.isEmpty) continue;
          final existing = dhcpMap[mac];
          if (existing == null) {
            dhcpMap[mac] = (hostname: comment, ip: ip);
          } else {
            dhcpMap[mac] = (
              hostname: existing.hostname ?? comment,
              ip: existing.ip ?? ip,
            );
          }
        }
      } catch (_) {}
    }

    // ═══ Tier 2 كامل — يُرجع النسخة النهائيّة ═══
    return tier1.copyWith(
      clientsRead: clientsRead,
      capsRead: capsRead,
      wirelessInterfaces:
          wirelessRows.map(MikrotikWireless.fromApiMap).toList(),
      w60gLinks: w60gLinks,
      wirelessClients: wirelessClients.map((c) {
        final macUpper = (c['mac-address'] ?? '').toUpperCase();
        final dhcp = dhcpMap[macUpper];
        return MikrotikWirelessClient.fromApiMap(
          c,
          hostname: dhcp?.hostname,
          ip: dhcp?.ip,
        );
      }).toList(),
    );
  }

  /// «معدّل CCQ» للسكتر بالقراءة الخفيفة (١٥ ديسمبر): واجهات البثّ القديمة بقائمة خصائص صغيرة، ثمّ monitor ‏overall-tx-ccq
  /// وعدد المشتركين لكلٍّ — موزوناً بالمشتركين. لا حزمة wireless (wifi بـRouterOS 7، CCR) أو رفضٌ أو مهلة ⇒ null.
  ///
  /// ٢٠ ديسمبر (المالك على صورته لقائمة الأجهزة: «زمن الرد خلي بيه عدد المشتركين يطلع»): الأمران نفساهما يعطيان **عدد
  /// المشتركين** (registered-clients — كان يُستعمل وزناً ثمّ يُرمى) بلا أمرٍ جديد: يُعرف حين تجيب به **كلّ** واجهات البثّ
  /// المفعّلة، وإلّا null (عدٌّ ناقص رقمٌ يكذب). متوسّط إشارتهم يحتاج جدول المشتركين — ليس هنا (القاعدة: الخفيفة بلا الجدول).
  ///
  /// ومنهما أيضاً («تشابك التردّدات»): القناة الفعليّة والضجيج وعدد المشتركين لكلّ واجهة بثٍّ ([MikrotikStats.lightRadios]) —
  /// أعمدةٌ أكثر في الردّين نفسيهما. [allRadios] (شاشة التردّدات وحدها): يُسأل monitor المحطّة أيضاً، فقناتها لا تُعرف من
  /// إعدادها؛ وبلاه راديو غير البثّ (محطّة وصلةٍ على لوحةٍ بكرتين) لا يُسأل و`partial` true — تلك الشاشة تعيد سؤاله.
  static Future<({int? ccq, int? clients, List<MikrotikWireless> radios, bool partial})> _lightSector(RouterOsChannel ch,
      {bool allRadios = false}) async {
    try {
      final rows = await ch
          .query(['/interface/wireless/print', '=.proplist=name,mode,disabled,frequency,channel-width,band,ssid,master-interface'])
          .timeout(const Duration(seconds: 4));
      var sum = 0;
      var n = 0;
      int? lone;
      var total = 0;
      var radios = 0;
      var counted = true;
      var partial = false;
      final seen = <MikrotikWireless>[];
      for (final w in rows) {
        final name = w['name'] ?? '';
        if (name.isEmpty || (w['disabled'] ?? '').toLowerCase() == 'true') continue;
        final ap = MikrotikWireless.apMode(w['mode'] ?? '');
        if (!ap && !allRadios) {
          if ((w['master-interface'] ?? '').isEmpty) partial = true;
          continue;
        }
        if (ap) radios++;
        final r = await ch
            .query([
              '/interface/wireless/monitor',
              '=numbers=$name',
              '=once=',
              '=.proplist=overall-tx-ccq,registered-clients,channel,noise-floor'
            ])
            .timeout(const Duration(seconds: 4));
        if (r.isNotEmpty) MikrotikWireless.putMonitor(w, r.first);
        // الافتراضيّة معها بعلامة أمّها ([MikrotikWireless.masterInterface]): تبثّ على قناتها — ليست راديو ثانياً في الجوّ،
        // لكنّ شبكتها ومشتركيها على ذلك الراديو
        seen.add(MikrotikWireless.fromApiMap(w));
        if (!ap) continue;
        // بلا رقمٍ في الردّ (راديو لا يعمل، إصدارٌ لا يرجعه) ⇒ العدد مجهولٌ للجهاز كلّه؛ ووزن المعدّل صفرٌ كما كان.
        final known = r.isEmpty ? null : int.tryParse((r.first['registered-clients'] ?? '').replaceAll(RegExp(r'[^0-9]'), ''));
        if (known == null) {
          counted = false;
        } else {
          total += known;
        }
        final v = r.isEmpty ? null : MikrotikWireless.ccqOrNull(r.first['overall-tx-ccq']);
        if (v == null) continue;
        final k = known ?? 0;
        if (k > 0) {
          sum += v * k;
          n += k;
        } else {
          lone ??= v;
        }
      }
      return (ccq: n > 0 ? (sum / n).round() : lone, clients: radios > 0 && counted ? total : null, radios: seen, partial: partial);
    } catch (_) {
      return (ccq: null, clients: null, radios: const <MikrotikWireless>[], partial: false);
    }
  }

  /// إعادة تشغيل الراوتر عبر `/system/reboot` (Binary API).
  /// **مهم**: الراوتر يقطع الاتصال فوراً بعد استقبال الأمر — نتوقّع socket
  /// exception طبيعي (يعني الأمر وصل). نُطلق success في هذي الحالة.
  static Future<void> rebootDevice({
    required String ip,
    required int port,
    required String user,
    required String pass,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = MikrotikBinaryClient(
      host: ip,
      port: port,
      user: user,
      pass: pass,
      timeout: timeout,
    );
    try {
      await client.connect();
      await client.login();
      try {
        // نُرسل الأمر — RouterOS قد يقطع الاتصال قبل الرد
        await client.query(['/system/reboot']);
      } catch (e) {
        // Socket closure = الراوتر بدأ يُعيد التشغيل (متوقّع)
        final msg = e.toString();
        if (msg.contains('closed') ||
            msg.contains('timeout') ||
            msg.contains('reset') ||
            msg.contains('reboot')) {
          return; // ← نجاح: الأمر وصل والراوتر بدأ
        }
        rethrow; // خطأ حقيقي (auth، socket refuse)
      }
    } catch (e) {
      if (e is MikrotikException) rethrow;
      throw MikrotikException(_translateSocketError(e));
    } finally {
      try {
        await client.close();
      } catch (_) {}
    }
  }

  static String _translateSocketError(dynamic e) {
    final msg = e.toString();
    if (msg.contains('SocketException') && msg.contains('refused')) {
      return 'الراوتر رفض الاتصال — تأكّد /ip service enable api على المنفذ 8728';
    }
    if (msg.contains('timed out') || msg.contains('timeout')) {
      return 'انتهت مهلة الاتصال — تأكّد أنك على شبكة الراوتر';
    }
    if (msg.contains('Network is unreachable')) {
      return 'الشبكة غير قابلة للوصول — تحقّق من الاتصال';
    }
    return 'خطأ اتصال: $msg';
  }

  /// صفوف /interface/bridge/port ← اسم البريدج: منافذه (بلا المعطّلة)، بترتيبها في الراوتر.
  static Map<String, List<String>> parseBridgePorts(
      List<Map<String, String>> rows) {
    final out = <String, List<String>>{};
    for (final r in rows) {
      final br = (r['bridge'] ?? '').trim();
      final port = (r['interface'] ?? '').trim();
      if (br.isEmpty || port.isEmpty) continue;
      if ((r['disabled'] ?? '').toLowerCase() == 'true') continue;
      (out[br] ??= <String>[]).add(port);
    }
    return out;
  }

  static int _asInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  static int _calcMemUsed(Map<String, String> resource) {
    final total = _asInt(resource['total-memory']);
    final free = _asInt(resource['free-memory']);
    if (total == 0) return 0;
    return (((total - free) / total) * 100).round();
  }

  /// 2026-08-20: SSH fallback لـregistration-table.
  /// RouterOS 6.49.x + Binary API لديه bug: reg-table يرجع !done مع 0 rows
  /// حتى لو الجهاز فيه عملاء. SSH يستعمل نفس الـshell الي يستعمله Winbox
  /// terminal — يعطي مخرجات كاملة بلا API quirks.
  ///
  /// نستعمل MikroTik script يطبع كل الحقول المطلوبة بصيغة ثابتة معروفة
  /// (بدل الاعتماد على `terse` الذي على 6.49.x لا يُخرج signal/rate/ccq
  /// تلقائياً — فقط mac-address و interface).
  static Future<List<Map<String, String>>> _fetchClientsViaSsh(
    String ip,
    String user,
    String pass,
  ) async {
    SSHClient? client;
    SSHSocket? socket;
    try {
      socket =
          await DeviceNet.ssh(ip, 22, timeout: const Duration(seconds: 6));
      client = SSHClient(
        socket,
        username: user,
        onPasswordRequest: () => pass,
        onUserInfoRequest: (req) async => req.prompts.map((_) => pass).toList(),
      );
      await client.authenticated.timeout(const Duration(seconds: 6));
      // 2026-08-20: MikroTik script يجمع كل الحقول من registration-table.
      // كل client يُطبع بسطر واحد بصيغة "key=value|key=value|..." — الـpipe
      // يفصل الحقول والـSTART يفصل السجلّات. تجنّبنا newline بين حقول (لأنّه
      // SSH terminal يضيف \r\n قد يخرّب parse). الحقول مضمونة exist عبر :toarray.
      const script = ':local out ""; '
          ':foreach id in=[/interface wireless registration-table find] do={ '
          ':local r [/interface wireless registration-table get \$id]; '
          ':set out (\$out . "START|mac=" . (\$r->"mac-address") . '
          '"|iface=" . (\$r->"interface") . '
          '"|name=" . (\$r->"radio-name") . '
          '"|sig=" . (\$r->"signal-strength") . '
          '"|txsig=" . (\$r->"tx-signal-strength") . '
          '"|snr=" . (\$r->"signal-to-noise") . '
          '"|txccq=" . (\$r->"tx-ccq") . '
          '"|rxccq=" . (\$r->"rx-ccq") . '
          '"|txr=" . (\$r->"tx-rate") . '
          '"|rxr=" . (\$r->"rx-rate") . '
          '"|up=" . (\$r->"uptime") . '
          '"|comment=" . (\$r->"comment") . "\\r\\n") '
          '}; :put \$out';
      final out = utf8.decode(
        await client.run(script).timeout(const Duration(seconds: 10)),
        allowMalformed: true,
      );
      if (kDebugMode) {
        final preview = out.length > 400 ? out.substring(0, 400) : out;
        DevLog.trace(() => '📥 [mikrotik SSH] raw:\n$preview');
      }
      return _parseSshScript(out);
    } finally {
      client?.close();
      try {
        socket?.close();
      } catch (_) {}
    }
  }

  /// Parse SSH script output — كل record يبدأ بـSTART| وينتهي بـ\r\n.
  /// نُحوّل المفاتيح المختصرة (mac, iface, sig...) لأسماء API القياسيّة
  /// (mac-address, interface, signal-strength...) لتوافق مع fromApiMap.
  static List<Map<String, String>> _parseSshScript(String text) {
    final results = <Map<String, String>>[];
    // كل record: "START|mac=xx|iface=xx|..."
    final records = text.split('START|').where((s) => s.trim().isNotEmpty);
    for (final rec in records) {
      // نقطع عند أوّل \r أو \n لأن record واحد سطر واحد
      final line = rec.split(RegExp(r'[\r\n]')).first;
      if (line.isEmpty) continue;
      final map = <String, String>{};
      for (final pair in line.split('|')) {
        final eq = pair.indexOf('=');
        if (eq < 1) continue;
        final key = pair.substring(0, eq).trim();
        final val = pair.substring(eq + 1).trim();
        if (val.isEmpty) continue;
        // Map قصر → API standard
        switch (key) {
          case 'mac':
            map['mac-address'] = val;
            break;
          case 'iface':
            map['interface'] = val;
            break;
          case 'name':
            map['radio-name'] = val;
            break;
          case 'sig':
            map['signal-strength'] = val;
            break;
          case 'txsig':
            map['tx-signal-strength'] = val;
            break;
          case 'snr':
            map['signal-to-noise'] = val;
            break;
          case 'txccq':
            map['tx-ccq'] = val;
            break;
          case 'rxccq':
            map['rx-ccq'] = val;
            break;
          case 'txr':
            map['tx-rate'] = val;
            break;
          case 'rxr':
            map['rx-rate'] = val;
            break;
          case 'up':
            map['uptime'] = val;
            break;
          case 'comment':
            map['comment'] = val;
            break;
        }
      }
      if (map.containsKey('mac-address')) {
        results.add(map);
      }
    }
    return results;
  }
}

/// alias حتى الـ UI يبقى نفسه
typedef MikrotikException = MikrotikBinaryException;

/// طريقٌ لا يوصَل إليه (منفذ مقفول · مهلة · لا REST) — يُجرَّب التالي. لا يخرج من `MikrotikApi`.
class _RouteUnavailable implements Exception {
  _RouteUnavailable(this.cause);
  final Object cause;
}

/// حالة مروحة أو PSU
class MikrotikHealthItem {
  final String name; // 'fan1', 'psu1', 'sfp'
  final String? valueStr; // '4185 RPM' أو 'ok' أو '38 C'
  final int? intValue; // RPM أو Temp (لو رقمي)
  final bool? isOk; // true=ok، false=fail (لـPSU state)
  const MikrotikHealthItem({
    required this.name,
    this.valueStr,
    this.intValue,
    this.isOk,
  });
}

class MikrotikStats {
  final int cpuLoad;
  final int memUsedPercent;
  final int memTotalBytes;
  final int memFreeBytes;
  final String uptime;
  final String version;
  final String boardName;
  final String architectureName;
  final int cpuCount;
  final int cpuFrequencyMhz;
  final int? temperature; // °C من /system/health (CPU-preferred)
  final double? voltage; // V (CCR1009 نعم، CCR2116 لا)

  /// تيّار المزوّدات (A) وما تسحبه أجهزة الـPoE (W) — من /system/health إن قرأها الطراز (netPower · CRS PoE).
  final double? currentAmps;
  final double? powerWatts;
  final List<MikrotikHealthItem> fans; // fan1-speed, fan2-speed, ...
  final List<MikrotikHealthItem> psus; // psu1-state, psu2-state
  final List<MikrotikHealthItem>
      extraTemps; // sfp-temperature، switch-temperature، board-temperature
  final List<MikrotikInterface> interfaces;
  final int pppActiveCount;
  final List<MikrotikWireless> wirelessInterfaces;
  final List<MikrotikWirelessClient> wirelessClients;

  /// وصلات 60 GHz من `/interface/w60g/monitor` — واحدةٌ لكلّ واجهة w60g ردّت.
  final List<MikrotikW60gLink> w60gLinks;

  /// الطريق الذي قُرئ منه: «API» · «الويب» · «SSH» · «SNMP» — يُعرض في رأس اللوحة حين لا يكون الـAPI.
  final String via;

  /// المعالج والذاكرة مقروءان فعلاً — SNMP على SwOS (CSS) لا يحملهما، فيُعرضان «—» لا «0٪» (٢٧ أكتوبر).
  final bool cpuKnown;
  final bool memKnown;

  /// أعضاء كلّ بريدج: اسم البريدج ← منافذه (من /interface/bridge/port). فارغٌ إن لا بريدج،
  /// أو في الوضع الخفيف (vitalsOnly) حيث لا تُعرض المنافذ.
  final Map<String, List<String>> bridgePorts;

  /// جدول العملاء اللاسلكيّين قُرئ فعلاً — فراغ [wirelessClients] «لا أحد الآن» صادقة، لا مهلةٌ أو خطأٌ أسقطه.
  ///
  /// ٩ نوفمبر (المالك: «مرات اكو اجهزه… بقسم فحص الاجهزه يكول لم يقرا»، والتحقيق): جدول التسجيل انتهت مهلته (١٢ث) فوصلت القائمة
  /// فارغةً كأنّها قُرئت ⇒ «ما عليه أحد الآن — كانوا N» كاذبة. الطبقة الأولى/القراءة الخفيفة false دائماً، والقرّاء يضعونها
  /// صراحةً؛ والمبنيّ يدويّاً (اختبار، لقطة) قراءةٌ كاملة.
  final bool clientsRead;

  /// جدول الواجهات قُرئ كاملاً (الاسم والنوع والحال والتفعيل). SNMP يمسح كلّ عمودٍ وحده (SwOS دائماً، وRouterOS بعد رفض الأعمدة
  /// المتوازية) ومهلةٌ في أحدها كانت تُبتلع: منافذ فارغة ⇒ «سويج · سليم»، أو حالٌ ضائع ⇒ «المنافذ 0/N» كاذبة (المراجعة الثانية).
  /// false ⇒ لا واجهات تُبنى، و«المنافذ ما انقرت». الـAPI يرمي إن لم يُقرأ `/interface/print` — هناك true دائماً.
  final bool portsRead;

  /// جدول تسجيل CAPsMAN (`/caps-man/registration-table/print`) أجاب — عملاء واجهات «cap» (راديوات الـCAP البعيدة
  /// على مديرها) مقروءون، فلا تبقى «مجهولة» (مراجعة 180). false افتراضاً: لا يُدّعى ما لم يُسأل.
  final bool capsRead;

  /// «معدّل CCQ» للسكتر من **القراءة الخفيفة** (١٥ ديسمبر — للجدول والبطاقات بلا جلسةٍ كاملة): monitor ‏overall-tx-ccq
  /// لواجهات البثّ أو SNMP ‏.10، موزوناً بعدد مشتركي كلّ راديو. الكاملة تحسبه من واجهاتها ([sectorCcqAll]).
  final int? lightSectorCcq;

  /// عدد مشتركي واجهات البثّ من **القراءة الخفيفة** (٢٠ ديسمبر — صفّ قائمة الأجهزة وفرزها): registered-clients (monitor) أو
  /// عمود العملاء ‎.6 بالـSNMP — ما كان يُقرأ وزناً للمعدّل. null = لم يُعرف (لا صفر). الكاملة لا تملؤه — عندها القائمة نفسها
  /// ([wirelessClients]).
  final int? lightSectorClients;

  /// راديوات الجهاز من **القراءة الخفيفة** (٢٠ ديسمبر، «تشابك التردّدات»): واجهات البثّ المفعّلة بقناتها الفعليّة وضجيجها
  /// وعدد مشتركيها (والافتراضيّة منها بعلامة أمّها)، ومعها المحطّات حين تُطلب ([MikrotikApi.fetchStatsFor] ‏allRadios).
  /// الكاملة تحملها [wirelessInterfaces] نفسها.
  final List<MikrotikWireless> lightRadios;

  /// في الجهاز راديو مفعّل لم تسأله القراءة الخفيفة (غير بثّ، بلا allRadios) ⇒ [lightRadios] ناقصة.
  final bool lightRadiosPartial;

  /// «معدّل CCQ» للجهاز كلّه: كلّ واجهة بثٍّ ([sectorCcqOf]) موزونةً بعدد مشتركيها؛ بلا واجهاتٍ مقروءة ⇒ رقم القراءة الخفيفة.
  int? get sectorCcqAll {
    var sum = 0;
    var n = 0;
    int? lone;
    for (final w in wirelessInterfaces) {
      final v = sectorCcqOf(w);
      if (v == null) continue;
      final k = wirelessClients.where((c) => c.iface == w.name).length;
      if (k > 0) {
        sum += v * k;
        n += k;
      } else {
        lone ??= v;
      }
    }
    if (n > 0) return (sum / n).round();
    return lone ?? lightSectorCcq;
  }

  const MikrotikStats({
    required this.cpuLoad,
    required this.memUsedPercent,
    required this.memTotalBytes,
    required this.memFreeBytes,
    required this.uptime,
    required this.version,
    required this.boardName,
    required this.architectureName,
    required this.cpuCount,
    required this.cpuFrequencyMhz,
    this.temperature,
    this.voltage,
    this.currentAmps,
    this.powerWatts,
    this.fans = const [],
    this.psus = const [],
    this.extraTemps = const [],
    required this.interfaces,
    required this.pppActiveCount,
    this.wirelessInterfaces = const [],
    this.wirelessClients = const [],
    this.w60gLinks = const [],
    this.bridgePorts = const {},
    this.via = 'API',
    this.cpuKnown = true,
    this.memKnown = true,
    this.clientsRead = true,
    this.portsRead = true,
    this.capsRead = false,
    this.lightSectorCcq,
    this.lightSectorClients,
    this.lightRadios = const [],
    this.lightRadiosPartial = false,
  });

  bool get hasWireless => wirelessInterfaces.isNotEmpty;

  /// وصلة الـ60 GHz لواجهةٍ باسمها، أو null.
  MikrotikW60gLink? w60gLinkOf(String iface) {
    for (final l in w60gLinks) {
      if (l.iface == iface) return l;
    }
    return null;
  }

  /// البريدج الذي ينتمي له المنفذ (أو null).
  String? bridgeOf(String port) {
    for (final e in bridgePorts.entries) {
      if (e.value.contains(port)) return e.key;
    }
    return null;
  }

  /// 2026-08-20: هل هذا الجهاز AP (بمعنى يخدم عملاء)؟
  /// نستعمل هذا لعرض قسم "العملاء" حتى لو الحالة صفر (بدل ما نخفيه كلياً).
  ///
  /// ⚠️ لا تُحسب واجهات 60 GHz: عملاؤها ليسوا في جدول تسجيل، ووصلتها تُعرض في بطاقتها — وإلّا ظهر لكلّ LHG 60G قسم
  /// «العملاء المتّصلون (0)» بنصّ «registration-table فارغ» والوصلة تعمل.
  bool get isAccessPoint => wirelessInterfaces.any((w) => w.isAp && !w.is60g);

  /// «معدّل CCQ» لواجهة بثّ (١٥ ديسمبر) — [sectorCcq] بمشتركي هذه القراءة.
  int? sectorCcqOf(MikrotikWireless w) => sectorCcq(w, wirelessClients);

  /// «معدّل CCQ» لواجهة بثّ: ما يحسبه الجهاز ([MikrotikWireless.overallTxCcq] — موزونٌ بالترافيك كـWinbox)، وإلّا متوسّط
  /// CCQ مشتركيها على هذه الواجهة (طريق SSH، أو monitor رُفض). بلا CCQ أصلاً (wifi بـRouterOS 7، 60 GHz، SNMP بلا معدّل)
  /// أو بلا مشتركين ⇒ null — لا صفر.
  static int? sectorCcq(MikrotikWireless w, Iterable<MikrotikWirelessClient> clients) {
    if (!w.isAp || w.is60g) return null;
    final own = w.overallTxCcq;
    if (own != null) return own;
    final qs = [
      for (final c in clients)
        if (c.iface == w.name)
          if (MikrotikWireless.ccqOrNull(c.txCcq > 0 ? c.txCcq : c.rxCcq) case final q?) q,
    ];
    return qs.isEmpty ? null : (qs.reduce((a, b) => a + b) / qs.length).round();
  }

  int get upInterfacesCount =>
      interfaces.where((i) => i.running && !i.disabled).length;

  /// نسخة بحقول محدَّثة — يستعملها progressive rendering.
  /// Tier 1 يبني MikrotikStats مع system data فقط (interfaces=[]، wireless=[]).
  /// Tier 2 يستعمل هذي عشان يضيف wireless/registration بلا إعادة بناء كل شيء.
  MikrotikStats copyWith({
    List<MikrotikInterface>? interfaces,
    int? pppActiveCount,
    List<MikrotikWireless>? wirelessInterfaces,
    List<MikrotikWirelessClient>? wirelessClients,
    List<MikrotikW60gLink>? w60gLinks,
    bool? clientsRead,
    bool? portsRead,
    bool? capsRead,
    int? lightSectorCcq,
    int? lightSectorClients,
    List<MikrotikWireless>? lightRadios,
    bool? lightRadiosPartial,
  }) =>
      MikrotikStats(
        cpuLoad: cpuLoad,
        memUsedPercent: memUsedPercent,
        memTotalBytes: memTotalBytes,
        memFreeBytes: memFreeBytes,
        uptime: uptime,
        version: version,
        boardName: boardName,
        architectureName: architectureName,
        cpuCount: cpuCount,
        cpuFrequencyMhz: cpuFrequencyMhz,
        temperature: temperature,
        voltage: voltage,
        currentAmps: currentAmps,
        powerWatts: powerWatts,
        fans: fans,
        psus: psus,
        extraTemps: extraTemps,
        interfaces: interfaces ?? this.interfaces,
        pppActiveCount: pppActiveCount ?? this.pppActiveCount,
        wirelessInterfaces: wirelessInterfaces ?? this.wirelessInterfaces,
        wirelessClients: wirelessClients ?? this.wirelessClients,
        w60gLinks: w60gLinks ?? this.w60gLinks,
        bridgePorts: bridgePorts,
        via: via,
        cpuKnown: cpuKnown,
        memKnown: memKnown,
        clientsRead: clientsRead ?? this.clientsRead,
        portsRead: portsRead ?? this.portsRead,
        capsRead: capsRead ?? this.capsRead,
        lightSectorCcq: lightSectorCcq ?? this.lightSectorCcq,
        lightSectorClients: lightSectorClients ?? this.lightSectorClients,
        lightRadios: lightRadios ?? this.lightRadios,
        lightRadiosPartial: lightRadiosPartial ?? this.lightRadiosPartial,
      );
  int get downInterfacesCount =>
      interfaces.where((i) => !i.running && !i.disabled).length;
  int get memUsedBytes => memTotalBytes - memFreeBytes;
}

/// معلومات wireless interface (link / sector / AP)
class MikrotikWireless {
  final String name; // wlan1, wlan2, ...
  final String ssid;
  final String mode; // ap-bridge, station, station-bridge, wds-slave, ...
  final String band; // 5ghz-a, 5ghz-n, 2ghz-b/g/n, ...
  final int frequency; // MHz
  final int channelWidth; // MHz
  final int txPower; // dBm
  final bool disabled;
  final bool running;

  /// «Overall Tx CCQ» ٪ كما يحسبه جهاز البثّ (`/interface/wireless/monitor` أو SNMP ‏mtxrWlApOverallTxCCQ) — متوسّط CCQ
  /// مشتركيه موزوناً بترافيكهم. null = لم يُقرأ (طريق SSH بلا monitor، wifi بـRouterOS 7 بلا CCQ، أو بلا مشتركين).
  final int? overallTxCcq;

  /// نصّ `channel-width` كما كتبه الجهاز («20/40mhz-Ce») — منه اتّجاه الامتداد؛ [channelWidth] عرضه الكلّيّ رقماً.
  final String channelWidthRaw;

  /// القناة الفعليّة من `monitor` («5180/20-Ce/an(27dBm)») حين سُئل — تغلب الإعداد (التردّد «auto»، والمحطّة تتبع نقطتها).
  final String? monitorChannel;

  /// أرضيّة الضجيج dBm من `monitor` — null حين لم يُسأل أو لم يُرجعها.
  final int? noiseFloor;

  /// واجهةٌ افتراضيّة على راديو [masterInterface] — تبثّ على قناته، لا قناة لها.
  final String? masterInterface;

  /// عدد مشتركي هذه الواجهة كما يقوله الجهاز (`monitor` ‏registered-clients، أو عمود العملاء بالـSNMP) — null حين لم يُسأل
  /// أو لم يُجب برقم. الجلسة الكاملة تعدّهم من جدول المشتركين نفسه.
  final int? registeredClients;

  const MikrotikWireless({
    required this.name,
    required this.ssid,
    required this.mode,
    required this.band,
    required this.frequency,
    required this.channelWidth,
    required this.txPower,
    required this.disabled,
    required this.running,
    this.overallTxCcq,
    this.channelWidthRaw = '',
    this.monitorChannel,
    this.noiseFloor,
    this.masterInterface,
    this.registeredClients,
  });

  /// النطاق الذي يشغله هذا الراديو: القناة الفعليّة (monitor، أو عمود «band» بالـSNMP حين يحملها) ثمّ الإعداد. null حين لا
  /// يُعرف التردّد أو العرض (تردّد «auto» بلا monitor، محطّةٌ لم تُسأل).
  RadioBand? get radioBand {
    final live = RadioBand.fromMikrotikChannel(monitorChannel) ?? RadioBand.fromMikrotikChannel(band);
    if (live != null) return live;
    // المحطّة تمسح قائمة تردّدات وتتبع نقطتها — تردّد إعدادها ليس قناتها
    if (isStation) return null;
    return RadioBand.fromMikrotikConfig(frequency, channelWidthRaw) ??
        (frequency > 0 && channelWidth > 0 ? RadioBand.control(frequency, channelWidth) : null);
  }

  /// يضع حقلَي monitor (القناة والضجيج) في صفّ الواجهة قبل بنائه — بمفتاحين لا يتصادمان مع أعمدة الطباعة.
  static void putMonitor(Map<String, String> row, Map<String, String> monitor) {
    final ch = (monitor['channel'] ?? '').trim();
    if (ch.isNotEmpty) row['monitor-channel'] = ch;
    final nf = (monitor['noise-floor'] ?? '').trim();
    if (nf.isNotEmpty) row['monitor-noise-floor'] = nf;
    final rc = (monitor['registered-clients'] ?? '').trim();
    if (rc.isNotEmpty) row['monitor-registered-clients'] = rc;
  }

  /// «7» ⇒ 7 — وما ليس عدداً صِرفاً (فارغ، نصّ) ⇒ null: لا صفر مخترع.
  static int? countOrNull(String? raw) {
    final s = (raw ?? '').trim();
    return RegExp(r'^\d+$').hasMatch(s) ? int.parse(s) : null;
  }

  /// «-110» أو «-110dBm» ⇒ −110؛ وما ليس ضجيجاً معقولاً (غير سالب، أو دون −140) ⇒ null.
  static int? noiseOrNull(String? raw) {
    final m = RegExp(r'-?\d+').firstMatch(raw ?? '');
    final v = m == null ? null : int.tryParse(m.group(0)!);
    return v == null || v >= 0 || v < -140 ? null : v;
  }

  /// وضع بثّ (ap-bridge · bridge · ap…) — مشتركوه في جدول التسجيل.
  static bool apMode(String mode) => mode.startsWith('ap') || mode == 'bridge';

  /// نسبة CCQ صالحة (1–100) من «74» أو «74%» — والصفر (لا مشتركين/لا ترافيك) وما فوق المئة ⇒ null، لا رقمٌ كاذب.
  static int? ccqOrNull(Object? raw) {
    final v = raw is int ? raw : int.tryParse('${raw ?? ''}'.replaceAll(RegExp(r'[^0-9]'), ''));
    return v == null || v <= 0 || v > 100 ? null : v;
  }

  bool get isAp => apMode(mode);
  bool get isStation => mode.startsWith('station');
  bool get is60g => band == '60ghz';

  factory MikrotikWireless.fromApiMap(Map<String, String> j) {
    bool asBool(String? v) => v?.toLowerCase() == 'true';
    return MikrotikWireless(
      name: j['name'] ?? '',
      ssid: j['ssid'] ?? '',
      mode: j['mode'] ?? '',
      band: j['band'] ?? '',
      frequency: _iOrZero(j['frequency']),
      // 🐛 كان يحذف غير الأرقام: «20/40mhz-Ce» ⇒ 2040 MHz على الشاشة وفي فحص تداخل البرج ([RadioBand.mikrotikWidth]).
      channelWidth: RadioBand.mikrotikWidth(j['channel-width']) ?? 0,
      txPower: _iOrZero(j['tx-power']),
      disabled: asBool(j['disabled']),
      running: asBool(j['running']),
      overallTxCcq: ccqOrNull(j['overall-tx-ccq']),
      channelWidthRaw: j['channel-width'] ?? '',
      monitorChannel: _nonEmpty(j['monitor-channel']),
      noiseFloor: noiseOrNull(j['monitor-noise-floor']),
      masterInterface: _nonEmpty(j['master-interface']),
      registeredClients: countOrNull(j['monitor-registered-clients']),
    );
  }
}

/// وصلة 60 GHz كما يقرؤها `/interface/w60g/monitor =once=` (LHG 60G · wAP 60G · Cube 60G/60Pro · nRAY).
///
/// ⚠️ `signal` هنا **جودةٌ بالمئة (0–100) لا dBm** — والـdBm في `rssi`. الاسم يختلف بين الإصدارات: `mcs`/`phy-rate`
/// و`tx-mcs`/`tx-phy-rate`. ما لا يُرجعه الجهاز يبقى null فيُعرض «—» — لا صفر.
///
/// 🐛 ١٦ نوفمبر (المالك: «lhg60 سرعة الربط ماكو» + nRAY): **الطرفيّة وحدها تكتب الوحدة** («2.3Gbps» · «1540.0Mbps» ·
/// «160.9m» — طريق SSH). الـAPI والـREST يُرجعان **رقماً مجرّداً**: مرجع أوامر RouterOS ‏7.26 يصف `tx-phy-rate` و`distance`
/// بالنوع num كـ`free-memory` و`rx-bits-per-second` (رقمٌ خامٌ تنسّقه الطرفيّة وحدها)، وmktxp يصدّر tx-phy-rate بلا تحويل.
/// كان المحلّل يشترط الوحدة فيرفض الرقم: «سرعة الربط —» والمسافة غائبة على LHG 60G وnRAY (طريقهما API ‏8728)،
/// والإشارة والجودة تظهران لأنّها أرقامٌ بلا وحدة أصلاً. ⇒ [rateMbps] و[monitorMeters] يقبلان الشكلين.
class MikrotikW60gLink {
  final String iface;
  final bool connected;

  /// MHz — الفعليّ؛ الإعداد قد يكون «auto».
  final int? frequency;
  final String? remoteMac;

  /// dBm.
  final int? rssi;

  /// جودة الإشارة ٪ (0–100).
  final int? signalPercent;
  final int? mcs;
  final int? phyRateMbps;
  final double? distanceMeters;
  final int? txSector;
  final String? txSectorInfo;

  /// نسبة أخطاء الإرسال ٪.
  final int? packetErrorRate;

  /// محطّاتٌ متّصلة بهذه الواجهة (وضع ap-bridge) من `/interface/w60g/station`.
  final int stations;

  const MikrotikW60gLink({
    required this.iface,
    required this.connected,
    this.frequency,
    this.remoteMac,
    this.rssi,
    this.signalPercent,
    this.mcs,
    this.phyRateMbps,
    this.distanceMeters,
    this.txSector,
    this.txSectorInfo,
    this.packetErrorRate,
    this.stations = 0,
  });

  factory MikrotikW60gLink.fromMonitor(String iface, Map<String, String> m, {int stations = 0}) {
    int? asInt(String? v) {
      if (v == null) return null;
      final x = RegExp(r'-?\d+').firstMatch(v)?.group(0);
      return x == null ? null : int.tryParse(x);
    }

    final connected = const {'true', 'yes'}.contains((m['connected'] ?? '').toLowerCase());
    final pct = asInt(m['signal']);
    final rssi = asInt(m['rssi']);
    final freq = asInt(m['frequency']);
    return MikrotikW60gLink(
      iface: iface,
      connected: connected,
      frequency: freq != null && freq > 0 ? freq : null,
      remoteMac: _nonEmpty(m['remote-address']),
      // غير المتّصل لا إشارة له — أيّ رقمٍ يُرجعه بقايا آخر اتّصال.
      rssi: connected && rssi != null && rssi < 0 ? rssi : null,
      signalPercent: connected && pct != null && pct >= 0 && pct <= 100 ? pct : null,
      mcs: connected ? asInt(m['mcs'] ?? m['tx-mcs']) : null,
      phyRateMbps: connected ? rateMbps(m['phy-rate'] ?? m['tx-phy-rate']) : null,
      distanceMeters: connected ? monitorMeters(m['distance']) : null,
      txSector: connected ? asInt(m['tx-sector']) : null,
      txSectorInfo: connected ? _nonEmpty(m['tx-sector-info']) : null,
      packetErrorRate: connected ? asInt(m['tx-packet-error-rate']) : null,
      stations: stations,
    );
  }

  /// «2.31 Gbps» من الألف فما فوق، وإلّا «1540 Mbps» — للّوحة والنظرة العامّة معاً.
  static String rateText(int mbps) => mbps >= 1000 ? '${(mbps / 1000).toStringAsFixed(2)} Gbps' : '$mbps Mbps';

  static String distanceText(double m) => m >= 1000 ? '${(m / 1000).toStringAsFixed(2)} km' : '${m.round()} m';

  /// «28 · center» — رقم القطاع ثمّ وصفه كما يكتبه الجهاز.
  String? get sectorText => txSector == null ? null : (txSectorInfo == null ? '$txSector' : '$txSector · $txSectorInfo');

  /// سرعة الربط بالـMbps: «2.3Gbps» ← 2300 · «1540.0Mbps» ← 1540 (الطرفيّة)؛ ورقمٌ مجرّد (API/REST) تُعرف وحدته
  /// من مقداره: «2310000000» ← 2310 · «2310000» ← 2310 · «2310» ← 2310. «0»/«0bps»/فارغ/غير رقم ← null.
  ///
  /// لماذا المقدار يكفي بلا تخمين: سرعات 802.11ad/ay بين 27.5 Mbps ‏(MCS0) ونحو 9 Gbps، فمجالات الوحدات الثلاث لا تتداخل —
  /// بالـMbps أقلّ من 10 000، وبالـkbps بين 27 500 و9 000 000، وبالـbps من 27 500 000 فما فوق.
  static int? rateMbps(String? raw) {
    if (raw == null) return null;
    // قيمةٌ متعدّدة (محطّاتٌ على واجهةٍ واحدة) ⇒ الأولى؛ الوصلة نقطةٌ لنقطة.
    final s = raw.split(',').first.trim();
    final double mbps;
    final m = RegExp(r'([\d.]+)\s*([kKmMgG]?)bps').firstMatch(s);
    if (m != null) {
      final v = double.tryParse(m.group(1)!);
      if (v == null || v <= 0) return null;
      mbps = switch (m.group(2)!.toLowerCase()) {
        'g' => v * 1000,
        'm' => v,
        'k' => v / 1000,
        _ => v / 1000000,
      };
    } else {
      // المجرّد وحده — «0=…» أو نصٌّ آخر لا يُقرأ رقماً (لا رقم كاذب).
      if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(s)) return null;
      final v = double.parse(s);
      if (v <= 0) return null;
      mbps = v >= 10000000 ? v / 1000000 : (v >= 10000 ? v / 1000 : v);
    }
    return mbps < 1 || mbps > 100000 ? null : mbps.round();
  }

  /// مسافة الوصلة بالأمتار كما يُرجعها monitor: «160.9m» · «1.2km» (الطرفيّة)؛ والـAPI/REST رقمٌ مجرّد **بالسنتيمتر** —
  /// نوعه num (عددٌ صحيح) والطرفيّة تعرضه بمنزلتين («220.88m» = 22088)، ودليل W60G يكتب مسافة SNMP ‏`distance [cm]`
  /// (وLibreNMS يقسمها على 100000 كيلومتراً). رقمٌ بكسرٍ عشريّ بلا وحدة ⇒ أمتار (السنتيمتر لا كسر له).
  /// أبعد من 20 كم ⇒ null: لا وصلة 60 GHz بهذا الطول — رقمٌ كاذب لا يُعرض.
  static double? monitorMeters(String? raw) {
    if (raw == null) return null;
    final s = raw.split(',').first.trim();
    double? m = meters(s);
    if (m == null) {
      final bare = RegExp(r'^(\d+)(\.\d+)?$').firstMatch(s);
      if (bare == null) return null;
      final v = double.parse(s);
      if (v <= 0) return null;
      m = bare.group(2) == null ? v / 100 : v;
    }
    return m > 20000 ? null : m;
  }

  /// «160.9m» ← 160.9 · «1.2km» ← 1200 — بوحدته فقط؛ الرقم المجرّد لا يُقرأ هنا (وحدته معروفة في monitor وحده: [monitorMeters]).
  static double? meters(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'([\d.]+)\s*(km|m)\b').firstMatch(raw);
    final v = m == null ? null : double.tryParse(m.group(1)!);
    if (v == null || v <= 0) return null;
    return m!.group(2) == 'km' ? v * 1000 : v;
  }
}

/// عميل wireless متصل (من registration-table + DHCP lease enrichment)
class MikrotikWirelessClient {
  final String mac;
  final String iface; // wlan1, wlan2 — أي wireless انضمّ عليه
  final int signalStrength; // dBm — RX (كيف نستقبل من العميل)
  final int
      txSignalStrength; // dBm — TX (كيف العميل يستقبل منّا). 0 = غير متوفّر
  final int signalToNoise; // dB (SNR)
  final int txCcq; // Client Connection Quality % (0-100)
  final int rxCcq; // %
  final int txRate; // Mbps
  final int rxRate; // Mbps
  final int uptime; // seconds
  final String? comment; // من registration-table comment
  final String? hostname; // من DHCP host-name أو lease comment
  final String? ip; // من DHCP active-address

  // ── «وضع التوزيع» (٢٩ نوفمبر): ما يحمله صفّ جدول التسجيل نفسه لكلّ متّصل — مُعايَر على BaseBox 5 بـ6.49.19 ──
  /// معرّف الصفّ (`.id`، مثل «*1A1») — به يُفصل المتّصل (`registration-table/remove`).
  final String? regId;

  /// بايتاتٌ تراكميّة من `bytes` = «tx,rx»: tx من السكتر للمتّصل (تحميله)، rx منه إلينا. null = الصفّ بلاها.
  final int? txBytes;
  final int? rxBytes;

  /// معدّلٌ جاهز (بت/ث) تعطيه حزمة wifi في RouterOS 7 (`tx-bits-per-second`) — null في wireless القديم.
  final int? txBps;
  final int? rxBps;

  /// آخر عنوانٍ رآه السكتر لهذا المتّصل (`last-ip`) — غائبٌ لمحطّات الجسر.
  final String? lastIp;

  const MikrotikWirelessClient({
    required this.mac,
    required this.iface,
    required this.signalStrength,
    this.txSignalStrength = 0,
    required this.signalToNoise,
    required this.txCcq,
    required this.rxCcq,
    required this.txRate,
    required this.rxRate,
    required this.uptime,
    this.comment,
    this.hostname,
    this.ip,
    this.regId,
    this.txBytes,
    this.rxBytes,
    this.txBps,
    this.rxBps,
    this.lastIp,
  });

  /// أفضل اسم لعرض العميل: hostname (DHCP) > comment (registration) > MAC
  String get displayName => hostname ?? comment ?? mac;

  /// عرض الإشارة كما WinBox: "TX/RX" مثل "-36/-51". لو txSignal غير متوفّر
  /// نعرض الـRX فقط.
  String get signalDisplay {
    if (txSignalStrength != 0) return '$txSignalStrength/$signalStrength';
    return '$signalStrength';
  }

  /// إشارة المشترك عند الوكيل (٦ و٢٦ نوفمبر): كيف يستقبلنا أوّلاً، وإلّا ما نستقبله — لونها وترتيبها في كلّ عرض.
  int get agentSignal => txSignalStrength != 0 ? txSignalStrength : signalStrength;

  factory MikrotikWirelessClient.fromApiMap(
    Map<String, String> j, {
    String? hostname,
    String? ip,
  }) {
    // radio-name = اسم الجهاز البعيد (لو Mikrotik→Mikrotik) — يظهر في WinBox
    // كـidentity للـsector/client. أولويّة عالية للعرض.
    final radioName = _nonEmpty(j['radio-name']);
    final bytes = _pair(j['bytes']);
    return MikrotikWirelessClient(
      regId: _nonEmpty(j['.id']),
      txBytes: bytes?.$1,
      rxBytes: bytes?.$2,
      txBps: _intOrNull(j['tx-bits-per-second']),
      rxBps: _intOrNull(j['rx-bits-per-second']),
      lastIp: _ipOrNull(j['last-ip']),
      // RouterOS 7 wifi package أحياناً يستعمل `mac` بدل `mac-address`.
      mac: j['mac-address'] ?? j['mac'] ?? '',
      iface: j['interface'] ?? '',
      // RX signal — wireless: `signal-strength`، wifi7+: `signal`، CAPsMAN: `rx-signal` (كان «0 dBm» — مراجعة 180).
      signalStrength: _parseSignal(j['signal-strength'] ?? j['signal'] ?? j['rx-signal']),
      // TX signal — wireless: `tx-signal-strength`، wifi7+: `tx-signal`.
      txSignalStrength: _parseSignal(j['tx-signal-strength'] ?? j['tx-signal']),
      // SNR — wireless: `signal-to-noise`، wifi7+: `snr` أحياناً.
      signalToNoise: _iOrZero(j['signal-to-noise'] ?? j['snr']),
      txCcq: _iOrZero(j['tx-ccq']),
      rxCcq: _iOrZero(j['rx-ccq']),
      txRate: _parseRate(j['tx-rate']),
      rxRate: _parseRate(j['rx-rate']),
      uptime: _parseUptimeSeconds(j['uptime']),
      comment: _nonEmpty(j['comment']),
      // نُفضّل: DHCP hostname > radio-name (Mikrotik identity) > wireless comment > null
      hostname: hostname ?? radioName,
      ip: ip,
    );
  }

  /// «tx,rx» (عدّادا `bytes`/`packets`) ⇒ الزوج، أو null لأيّ شكلٍ آخر.
  static (int, int)? _pair(String? raw) {
    final p = (raw ?? '').split(',');
    if (p.length != 2) return null;
    final a = int.tryParse(p[0].trim());
    final b = int.tryParse(p[1].trim());
    return a == null || b == null || a < 0 || b < 0 ? null : (a, b);
  }

  static int? _intOrNull(String? raw) {
    final v = int.tryParse((raw ?? '').trim());
    return v == null || v < 0 ? null : v;
  }

  /// عنوان IPv4 صالح غير صفريّ، أو null.
  static String? _ipOrNull(String? raw) {
    final s = (raw ?? '').trim();
    if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(s) || s == '0.0.0.0') return null;
    return s.split('.').every((o) => int.parse(o) <= 255) ? s : null;
  }

  /// "-58@1Mbps" أو "-58" → -58
  static int _parseSignal(String? raw) {
    if (raw == null) return 0;
    final m = RegExp(r'-?\d+').firstMatch(raw);
    return m == null ? 0 : (int.tryParse(m.group(0)!) ?? 0);
  }

  /// "270Mbps-40MHz/2S/SGI" → 270
  static int _parseRate(String? raw) {
    if (raw == null) return 0;
    final m = RegExp(r'(\d+)').firstMatch(raw);
    return m == null ? 0 : (int.tryParse(m.group(1)!) ?? 0);
  }

  /// "3w2d15h4m5s" → seconds
  static int _parseUptimeSeconds(String? raw) {
    if (raw == null || raw.isEmpty) return 0;
    int total = 0;
    final w = RegExp(r'(\d+)w').firstMatch(raw)?.group(1);
    final d = RegExp(r'(\d+)d').firstMatch(raw)?.group(1);
    final h = RegExp(r'(\d+)h').firstMatch(raw)?.group(1);
    final m = RegExp(r'(\d+)m(?!s)').firstMatch(raw)?.group(1);
    final s = RegExp(r'(\d+)s').firstMatch(raw)?.group(1);
    if (w != null) total += int.parse(w) * 604800;
    if (d != null) total += int.parse(d) * 86400;
    if (h != null) total += int.parse(h) * 3600;
    if (m != null) total += int.parse(m) * 60;
    if (s != null) total += int.parse(s);
    return total;
  }
}

int _iOrZero(dynamic v) {
  if (v == null) return 0;
  if (v is int) return v;
  return int.tryParse(v.toString()) ?? 0;
}

String? _nonEmpty(String? s) =>
    (s == null || s.trim().isEmpty) ? null : s.trim();

class MikrotikInterface {
  final String name;
  final String type;
  final bool running;
  final bool disabled;
  final int? mtu;
  final int? rxBytes;
  final int? txBytes;

  /// سرعة الـport الفعليّة من ethernet/monitor (مثل "1Gbps", "100Mbps")
  final String? linkSpeed;

  /// full-duplex من ethernet/monitor
  final bool fullDuplex;

  /// «الفحص الشامل» (٦ نوفمبر — المالك: «السوجات من حيث المتغيرات الحيوية فكر بيها بدقة»): من الصفوف نفسها، بلا طلبٍ زائد.
  /// half-duplex صريحٌ من الـmonitor (غيابه ليس half — منفذ SFP أو بلا ربط لا يكتبه).
  final bool halfDuplex;

  /// انقطاعات الربط منذ الإقلاع (`link-downs`)، وأخطاء الاستقبال والإرسال (`rx-error` + `tx-error`).
  final int? linkDowns;
  final int? errors;

  /// قدرة ضوء الـSFP المستقبَلة (dBm) وحال الـPoE (`powered-on` · `short-circuit` · `overload` · `voltage-too-low` …) من الـmonitor.
  final double? sfpRxPower;
  final String? poeStatus;

  const MikrotikInterface({
    required this.name,
    required this.type,
    required this.running,
    required this.disabled,
    this.mtu,
    this.rxBytes,
    this.txBytes,
    this.linkSpeed,
    this.fullDuplex = true,
    this.halfDuplex = false,
    this.linkDowns,
    this.errors,
    this.sfpRxPower,
    this.poeStatus,
  });

  /// Binary API يرجع كل القيم كـString — نحوّل نحن.
  /// monitor (اختياري) من /interface/ethernet/monitor يحوي rate + full-duplex
  factory MikrotikInterface.fromApiMap(
    Map<String, String> j, {
    Map<String, String>? monitor,
  }) {
    bool asBool(String? v) => v?.toLowerCase() == 'true';
    int? asInt(String? v) {
      if (v == null) return null;
      return int.tryParse(v);
    }

    return MikrotikInterface(
      name: j['name'] ?? '',
      type: j['type'] ?? '',
      running: asBool(j['running']),
      disabled: asBool(j['disabled']),
      mtu: asInt(j['actual-mtu'] ?? j['mtu']),
      rxBytes: asInt(j['rx-byte']),
      txBytes: asInt(j['tx-byte']),
      linkSpeed: monitor?['rate'],
      fullDuplex: monitor == null ? true : asBool(monitor['full-duplex']),
      halfDuplex: monitor?['full-duplex']?.toLowerCase() == 'false',
      linkDowns: asInt(j['link-downs']),
      errors: (j['rx-error'] == null && j['tx-error'] == null) ? null : (asInt(j['rx-error']) ?? 0) + (asInt(j['tx-error']) ?? 0),
      sfpRxPower: double.tryParse(monitor?['sfp-rx-power'] ?? ''),
      poeStatus: (monitor?['poe-out-status'] ?? '').trim().isEmpty ? null : monitor!['poe-out-status']!.trim(),
    );
  }
}
