import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../core/net/device_net.dart';
import '../core/util/dev_log.dart';
import '../models/radio_band.dart';
import 'ubnt_udapi.dart';

/// UBNT airOS SSH client — يستعمل SSH لتشغيل `mca-status` وجلب المعلومات.
///
/// **لماذا SSH بدل HTTP**:
/// - يعمل على كل إصدارات airOS 5/6/7/8 بدون فروقات
/// - LibreNMS + Zabbix + كل ISPs يستعملون SSH
/// - HTTP في airOS 5/6 القديم يواجه cookie/session/redirect issues
/// - user/pass نفسها للـweb (لا شيء إضافي)
///
/// **الأمر الرئيسي**: `mca-status` يُرجع نصّاً بصيغة key=value يشمل كل شيء.
/// **fallbacks**: `ubntbox status`، `iwconfig`، `/proc/*`، `ifconfig`.
class UbntApi {
  /// الاختبارات واللقطات: يُرجع إحصاءاتٍ جاهزة بدل جلسة SSH حقيقيّة (لا جهاز في بيئة الاختبار).
  @visibleForTesting
  static Future<UbntStats> Function()? debugFetch;

  /// عناوين أجهزةٍ عُرف أنّها من جيل udapi (Wave · LTU…) — تُقرأ بعدها بواجهة HTTPS مباشرةً بلا جلسة SSH أولى.
  static final Set<String> _udapiHosts = {};

  @visibleForTesting
  static void resetUdapiHostsForTest() => _udapiHosts.clear();

  /// المسار كاملاً على «طرفيّة» airOS مزيّفة: كلّ أمرٍ يرسله التطبيق للجهاز يمرّ بـ[run] بالنصّ نفسه الذي يذهب في SSH
  /// (الاختبار يحاكي جهازاً حقيقيّاً بلا شبكة). [run] يرمي ⇒ كما يرمي SSH (مهلة · خطأ).
  @visibleForTesting
  static Future<UbntStats> debugCollect(Future<String> Function(String cmd) run,
      {String ip = '192.0.2.10', void Function(UbntStats partial)? onPartialReady}) async {
    final r = await _collect((cmd, t) => run(cmd).timeout(t),
        ip: ip, user: 'ubnt', pass: 'test', timeout: const Duration(seconds: 10), onPartialReady: onPartialReady);
    return r.stats ?? await r.udapi!;
  }

  /// ناتج أمرٍ لا يحمل بيانات airOS: فارغ، أو «not found» من الطرفيّة، أو بلا سطر `مفتاح=قيمة` واحد.
  @visibleForTesting
  static bool noAirOsOutput(String out) {
    final t = out.trim();
    if (t.isEmpty) return true;
    if (RegExp(r'(^|\n)\s*-?(ash|sh|bash|busybox)?:?\s*[\w./-]+: (command )?not found', caseSensitive: false).hasMatch(t) &&
        !RegExp(r'^\s*[A-Za-z][\w.]*=\S', multiLine: true).hasMatch(t)) {
      return true;
    }
    return !RegExp(r'[A-Za-z][\w.]*=\S').hasMatch(t);
  }

  /// نافذة المعالج: سطر `cpu` المجمَّع من `/proc/stat` مرّتين بينهما ثانية. الجلسة خاملةٌ خلالها — مصافحة SSH وأوامرنا
  /// انتهت أو لم تبدأ — فما يُعدّ انشغال الجهاز بعمله لا بقراءتنا (كلّ جولةٍ جلسةٌ جديدة بمصافحةٍ ثقيلة على معالجٍ ضعيف،
  /// فالفرق بين جولتين كان سيحسبها عليه).
  @visibleForTesting
  static const cpuWindowCmd = 'head -n 1 /proc/stat;sleep 1;head -n 1 /proc/stat';

  /// نسبة انشغال المعالج من لقطتَي [cpuWindowCmd] — كما يحسبها `top`: (الكلّ − الخمول − انتظار القرص) ÷ الكلّ بين اللقطتين.
  /// سطر `cpu` (لا `cpu0`): user nice system idle [iowait irq softirq steal guest guest_nice] بوحدات USER_HZ؛ guest وguest_nice
  /// محسوبان داخل user/nice فلا يُجمعان ثانيةً. لقطةٌ ناقصة، عدّادٌ رجع (إعادة تشغيل)، أو نافذةٌ أقصر من 0.2ث ⇒ null («—»).
  @visibleForTesting
  static int? cpuPercentFromProcStat(String out) {
    final rows = <List<int>>[];
    for (final line in out.split('\n')) {
      final t = line.trim();
      if (!t.startsWith('cpu ')) continue;
      final nums = <int>[];
      for (final f in t.substring(4).trim().split(RegExp(r'\s+'))) {
        final v = int.tryParse(f);
        if (v == null || v < 0) break;
        nums.add(v);
      }
      if (nums.length >= 4) rows.add(nums);
    }
    if (rows.length < 2) return null;
    ({int total, int idle}) sum(List<int> r) {
      var total = 0;
      for (var i = 0; i < r.length && i < 8; i++) {
        total += r[i];
      }
      return (total: total, idle: r[3] + (r.length > 4 ? r[4] : 0));
    }

    final a = sum(rows.first), b = sum(rows.last);
    final dTotal = b.total - a.total;
    if (dTotal < 20) return null;
    final dIdle = b.idle - a.idle;
    if (dIdle < 0 || dIdle > dTotal) return null;
    return ((dTotal - dIdle) * 100 / dTotal).round().clamp(0, 100);
  }

  /// جلب صورة كاملة عن حالة الجهاز عبر SSH.
  ///
  /// **fallback usernames**: لو الـuser المُعدّ فشل بالـauth، نجرّب `ubnt`
  /// (default airOS) ثمّ `admin` ثمّ `root` — يحلّ 90% من مشاكل الـauth
  /// بدون تعديل يدوي.
  ///
  /// **Progressive rendering**: [onPartialReady] يُطلق بعد mca-status/dump
  /// (~500ms-1s) — UI يعرض device name, CPU, RAM, temp, signal فوراً بدل
  /// انتظار wstalist + ifconfig + link speed (~1-2s إضافيّة).
  static Future<UbntStats> fetchStats({
    required String ip,
    int port = 22,
    required String user,
    required String pass,
    Duration timeout = const Duration(seconds: 10),
    void Function(UbntStats partial)? onPartialReady,
  }) async {
    final fake = debugFetch;
    if (fake != null) {
      final s = await fake();
      onPartialReady?.call(s);
      return s;
    }
    if (_udapiHosts.contains(ip)) {
      final s = await UbntUdapi.fetch(host: ip, user: user, pass: pass);
      onPartialReady?.call(s);
      return s;
    }
    final userList = _buildUserFallback(user);
    UbntException? lastAuthErr;
    for (final u in userList) {
      try {
        // الحارس داخل `DevLog` — لا حاجة إلى `kDebugMode` هنا.
        DevLog.trace(() => '🔑 UBNT SSH try user="$u" pass_len=${pass.length} '
            'ip=$ip:$port');
        return await _fetchWithUser(
            ip: ip,
            port: port,
            user: u,
            pass: pass,
            timeout: timeout,
            onPartialReady: onPartialReady);
      } on UbntException catch (e) {
        if (kDebugMode) debugPrint('   ❌ $e');
        // auth error → جرّب الـuser التالي
        if (e.message.contains('اسم المستخدم') ||
            e.message.contains('SSH auth')) {
          lastAuthErr = e;
          continue;
        }
        rethrow;
      }
    }
    // كل الـusernames فشلت — رسالة واضحة للمستخدم
    // الخطأ الفعلي كان يُلتقط في `lastAuthErr` ويُهمَل، فيرى المستخدم
    // إرشاداً عامّاً بدل السبب (رفض اتصال · مضيف غير قابل للوصول ·
    // فشل مصادقة). النظير `rebootDevice` يستعمله أصلاً — نوحّدهما.
    throw UbntException(
        'فشل SSH auth مع كل الـusernames (${userList.join(", ")}).\n'
        'تحقّق من:\n'
        '  • SSH مفعّل على الجهاز (Services → SSH Server)\n'
        '  • الـpassword المدخل صحيح (طول=${pass.length})\n'
        '  • بعض airFiber يستعمل SSH-user منفصل عن web-user'
        '${lastAuthErr != null ? '\n\nآخر خطأ: ${lastAuthErr.message}' : ''}');
  }

  /// إعادة تشغيل الجهاز عبر SSH `reboot` command (مدعوم على airMax + airFiber).
  /// نُجرّب نفس الـfallback usernames مثل fetchStats.
  /// **مهم**: SSH session تنقطع فوراً بعد استقبال reboot — نتوقّع I/O error
  /// طبيعي (يعني الأمر وصل).
  static Future<void> rebootDevice({
    required String ip,
    int port = 22,
    required String user,
    required String pass,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final userList = _buildUserFallback(user);
    UbntException? lastAuthErr;
    for (final u in userList) {
      try {
        await _rebootWithUser(
            ip: ip, port: port, user: u, pass: pass, timeout: timeout);
        return; // نجح
      } on UbntException catch (e) {
        if (e.message.contains('اسم المستخدم') ||
            e.message.contains('SSH auth')) {
          lastAuthErr = e;
          continue;
        }
        rethrow;
      }
    }
    throw lastAuthErr ?? UbntException('فشل SSH auth للـreboot');
  }

  static Future<void> _rebootWithUser({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
  }) async {
    SSHClient? client;
    SSHSocket? socket;
    try {
      socket = await DeviceNet.ssh(ip, port, timeout: timeout);
      client = SSHClient(
        socket,
        username: user,
        onPasswordRequest: () => pass,
        onUserInfoRequest: (req) async => req.prompts.map((_) => pass).toList(),
      );
      await client.authenticated.timeout(timeout);
      // نُنفّذ الأمر — الجهاز يقطع الاتصال تقريباً فوراً بعد وصول reboot
      try {
        await client.run('reboot &').timeout(const Duration(seconds: 3));
      } catch (e) {
        // Socket closure / timeout = الجهاز بدأ يُعيد التشغيل (متوقّع)
        final msg = e.toString().toLowerCase();
        if (msg.contains('closed') ||
            msg.contains('timeout') ||
            msg.contains('reset') ||
            msg.contains('eof')) {
          return;
        }
        // خطأ آخر — قد يكون permission denied أو command not found
        rethrow;
      }
    } on SSHAuthAbortError {
      throw UbntException('اسم المستخدم أو كلمة المرور خطأ (SSH auth failed)');
    } on SSHAuthFailError {
      throw UbntException('اسم المستخدم أو كلمة المرور خطأ (SSH auth failed)');
    } on TimeoutException {
      throw UbntException('انتهت مهلة الاتصال');
    } catch (e) {
      if (e is UbntException) rethrow;
      throw UbntException('فشل reboot: $e');
    } finally {
      try {
        client?.close();
      } catch (_) {}
      try {
        socket?.close();
      } catch (_) {}
    }
  }

  /// أسماء الدخول بترتيب المحاولة (المحفوظ أوّلاً ثمّ الاحتياطيّات) — لجلسةٍ تُفتح مرّةً («وضع التوزيع»)، لا لنبضةٍ متكرّرة.
  static List<String> userCandidates(String user) => _buildUserFallback(user);

  /// نُنشئ قائمة usernames مرتّبة: الحاليّ أوّلاً، ثمّ الـfallbacks.
  static List<String> _buildUserFallback(String user) {
    final base = user.trim();
    final list = <String>[];
    if (base.isNotEmpty) list.add(base);
    for (final f in const ['ubnt', 'admin', 'root']) {
      if (!list.contains(f)) list.add(f);
    }
    return list;
  }

  /// محاولة واحدة بـuser محدّد — يُستدعى من fetchStats داخل حلقة الـfallback.
  static Future<UbntStats> _fetchWithUser({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
    void Function(UbntStats partial)? onPartialReady,
  }) async {
    SSHClient? client;
    SSHSocket? socket;
    try {
      socket = await DeviceNet.ssh(ip, port, timeout: timeout);
      // ندعم البروتوكولين: password auth (airOS العادي) + keyboard-interactive
      // (بعض airFiber ومعظم Debian-based servers) — كل الـchallenges نُجيبها
      // بنفس الـpass. بدون هذا، السيرفرات الي تدعم keyboard-interactive فقط
      // ترجع SSHAuthFailError حتى مع الـcreds الصحيحة.
      client = SSHClient(
        socket,
        username: user,
        onPasswordRequest: () => pass,
        onUserInfoRequest: (req) async {
          return req.prompts.map((_) => pass).toList();
        },
      );

      // ننتظر الـauth handshake صراحة — يفشل سريعاً على الـcreds الغلط
      // بدل انتظار timeout الأمر الأوّل. لو auth تمّ، نُكمل بأمان.
      await client.authenticated.timeout(timeout);
      final c = client;
      final r = await _collect(
        (cmd, t) async => utf8.decode(await c.run(cmd).timeout(t), allowMalformed: true),
        ip: ip,
        user: user,
        pass: pass,
        timeout: timeout,
        onPartialReady: onPartialReady,
      );
      if (r.udapi != null) return r.udapi!;
      return r.stats!;
    } on SSHAuthAbortError {
      throw UbntException('اسم المستخدم أو كلمة المرور خطأ (SSH auth failed)');
    } on SSHAuthFailError {
      throw UbntException('اسم المستخدم أو كلمة المرور خطأ (SSH auth failed)');
    } on TimeoutException {
      throw UbntException('انتهت مهلة الاتصال — تأكّد من IP وأن SSH مفعّل');
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('SocketException')) {
        throw UbntException('الجهاز غير قابل للوصول — تحقّق من الشبكة والـIP');
      }
      if (msg.contains('Connection refused')) {
        throw UbntException('SSH port 22 مغلق — تأكّد أن SSH مفعّل على الجهاز');
      }
      if (msg.contains('Handshake') || msg.contains('SSH')) {
        throw UbntException('فشل SSH handshake: $msg');
      }
      throw UbntException('خطأ: $msg');
    } finally {
      try {
        client?.close();
      } catch (_) {}
      try {
        socket?.close();
      } catch (_) {}
    }
  }

  /// ما بعد الدخول كلّه: أوامر الجهاز وتحليلها. [run] = أمرٌ واحد بمهلته يعيد خرجه نصّاً — جلسة SSH في الإنتاج، وطرفيّة airOS
  /// مزيّفة في الاختبار ([debugCollect]). gen3 (Wave · LTU) ⇒ `udapi` مستقبلاً يُعاد كما هو.
  static Future<({UbntStats? stats, Future<UbntStats>? udapi})> _collect(
    Future<String> Function(String cmd, Duration timeout) run, {
    required String ip,
    required String user,
    required String pass,
    required Duration timeout,
    void Function(UbntStats partial)? onPartialReady,
  }) async {
    // نجرّب mca-dump أوّلاً (JSON منظّم، أوثق للأجهزة الحديثة airFiber/airMax AC)
    // ثمّ fallback إلى mca-status (key=value، للـXM/AC القديمة)
    String output = '';
    bool isJsonDump = false;

    try {
      output = (await run('mca-dump', timeout)).trim();
      if (output.startsWith('{') || output.startsWith('[')) {
        isJsonDump = true;
      }
    } catch (_) {}

    if (!isJsonDump) {
      try {
        output = await run('mca-status', timeout);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('⚠️ mca-status failed: $e — trying ubntbox status');
        }
        output = await run('ubntbox status', timeout);
      }
    }

    if (!isJsonDump && noAirOsOutput(output)) {
      // UISP gen3 (Wave · LTU…، فُحص على Wave Long-Range ٢٧ أكتوبر): لا أدوات airOS إطلاقاً — الطرفيّة تطبع
      // «ash: mca-status: not found» لا فراغاً — وبياناته في خدمة udapi التي تكشفها واجهة الويب؛ نقرؤها بنفس
      // بيانات الدخول عبر HTTPS ونتذكّر العنوان.
      String? board;
      try {
        board = await run('cat /etc/board.json 2>/dev/null', const Duration(seconds: 4));
      } catch (_) {}
      if (UbntUdapi.productFromBoardJson(board) != null) {
        _udapiHosts.add(ip);
        // تُعاد بلا انتظارٍ داخل try الجلسة — أخطاء udapi تصل كما هي (كما كانت).
        return (stats: null, udapi: UbntUdapi.fetch(host: ip, user: user, pass: pass));
      }
      throw UbntException('لم نستلم بيانات — تحقّق من صلاحيّات المستخدم');
    }

    // ⚠️ الحمولة الخام في `trace` وحدها.
    //
    // خمسون سطراً لكلّ جهاز UBNT في كلّ نبضة — وهي آخر ما بقي يُغرق
    // السجلّ بعد إسكات ميكروتك. والسجلّ الذي لا يُقرأ يُخفي العطل
    // الذي نبحث عنه.
    //
    // ارفع `DevLog.level` إلى `verbose` حين تُشخّص جلسةً بعينها.
    DevLog.trace(() =>
        '══════ UBNT output (${isJsonDump ? "JSON" : "key=value"}) ══════\n'
        '${output.substring(0, output.length > 2000 ? 2000 : output.length)}\n'
        '════════════════════════════════');

    // لو JSON: نحوّله لـflat map key=value ليعمل مع نفس الـparser
    final parsed =
        isJsonDump ? _flattenMcaDump(output) : _parseMcaStatus(output);

    // airFiber 60: أوامر إضافيّة لجلب wireless info (يفشل بصمت لغير airFiber)
    try {
      final afOut = (await run('af-status 2>/dev/null', const Duration(seconds: 4))).trim();
      if (afOut.isNotEmpty) {
        if (kDebugMode) {
          debugPrint('🔵 af-status output (first 1500 chars):');
          debugPrint(
              afOut.substring(0, afOut.length > 1500 ? 1500 : afOut.length));
        }
        if (afOut.startsWith('{')) {
          _mergeFromJson(parsed, afOut);
        }
      }
    } catch (_) {}

    // المعالج: نقيسه نحن دائماً في ثانيةٍ هادئة من `/proc/stat` (الأمر المجمَّع)، ونسبة الجهاز نفسه تُنحّى حتى يفشل قياسنا.
    // ١٤ ديسمبر (وكيلٌ على PowerBeam M5: «بالتطبيق 80/90 وداخل السكتر 40/30»): `cpuUsage` في mca-status هو ما يعرضه الجهاز
    // نفسه — airOS 6.3.2 (فُكّ من الـfirmware الرسميّ): `infctld` يكتب كلّ ثانية في /var/run/cpu_load انشغال الثانية الماضية
    // (الكلّ − الخمول − انتظار القرص، كـ[cpuPercentFromProcStat] حرفاً)، ومنه تقرأ صفحة الجهاز وmca-status. لكنّ mca-status
    // يجري فور فتح جلسة SSH، فالثانية التي يرويها هي ثانية مصافحتنا (ثقيلةٌ على معالج MIPS 400–560MHz) ⇒ 80–90 والجهاز
    // يعرض 30–40. نافذتنا تأتي بعد ذلك والجلسة خاملة، بمعادلة الجهاز نفسها. وما جاء باسم `cpuload` كذلك (لم يُتحقَّق منه
    // على كلّ إصدار) — كلاهما لا يظهر في القراءة الأولى.
    final reportedCpuUsage = parsed.remove('cpuUsage');
    final reportedCpuload = parsed.remove('cpuload');

    // ⚡ Tier 1 partial: mca-status + af-status جاهز.
    // UI يعرض device name/CPU/RAM/temp/signal فوراً بدل انتظار wstalist +
    // ifconfig + link speeds (~1-2s إضافيّة).
    if (onPartialReady != null) {
      try {
        final partial = UbntStats.fromMcaStatus(
            Map<String, String>.from(parsed), // نسخة عشان لا نعدّلها
            interfaces: const [],
            wstalistStations: const [],
            stationsRead: false);
        onPartialReady(partial);
      } catch (_) {}
    }

    // **Batched command** — بدل 4 SSH round-trips منفصلة (wstalist + uptime +
    // المعالج + iwconfig + ifconfig) الي كانت تستهلك ~15s على أجهزة بطيئة،
    // نجمعهم في shell command واحد مع فاصل مُميّز. RouterOS SSH يدعم `;`
    // لتسلسل الأوامر. الفاصل ==SECTION== يساعد الـparser يفصل الأقسام.
    // القسم الثالث كان `cat /proc/loadavg` — صار نافذة المعالج ([cpuWindowCmd]) لكلّ جهاز (١٤ ديسمبر: حتى من يذكر نسبته).
    //
    // fallback: لو الأمر المُجمَّع فشل (بعض airOS القديم يقفل shell)،
    // نرجع لسلوك القديم بأوامر منفصلة.
    String batchedOut = '';
    const marker = '===MYSVCS_SECTION===';
    try {
      final cmd = [
        'wstalist 2>/dev/null',
        'echo $marker',
        'cat /proc/uptime',
        'echo $marker',
        cpuWindowCmd,
        'echo $marker',
        'iwconfig 2>/dev/null',
        'echo $marker',
        'ifconfig',
      ].join(';');
      // ثانية النافذة فوق السقف القديم (8ث) — لا تُسقط جهازاً بطيئاً كان يلحق.
      batchedOut = await run(cmd, const Duration(seconds: 9));
    } catch (_) {
      batchedOut = '';
    }

    String wstaOut = '', uptimeOut = '', cpuOut = '', iwOut = '', ifOut = '';
    if (batchedOut.isNotEmpty) {
      final parts = batchedOut.split(marker);
      wstaOut = parts.isNotEmpty ? parts[0].trim() : '';
      uptimeOut = parts.length > 1 ? parts[1].trim() : '';
      cpuOut = parts.length > 2 ? parts[2].trim() : '';
      iwOut = parts.length > 3 ? parts[3] : '';
      ifOut = parts.length > 4 ? parts[4] : '';
    }
    // 2026-08-20: wstalist recovery — إذا الأمر المُجمَّع نجح لكن wstaOut
    // فارغ أو مقطوع (بعض airOS firmware تدمج stdout للأوامر المتسلسلة
    // بشكل يخرّب parsing)، أعد جلب wstalist منفصلاً. بدون هذا: AP
    // بعملاء متصلين يعرض "لا يوجد عملاء" بلا سبب حقيقي.
    if (batchedOut.isNotEmpty && !wstaOut.startsWith('[')) {
      try {
        final r = (await run('wstalist 2>/dev/null', const Duration(seconds: 5))).trim();
        if (r.startsWith('[')) {
          wstaOut = r;
          if (kDebugMode) {
            debugPrint('🟢 [ubnt] wstalist recovered via fallback fetch');
          }
        }
      } catch (_) {}
    }
    if (batchedOut.isEmpty) {
      // fallback: أوامر منفصلة (سلوك قديم)
      try {
        wstaOut = (await run('wstalist 2>/dev/null', const Duration(seconds: 4))).trim();
      } catch (_) {}
      try {
        uptimeOut = (await run('cat /proc/uptime', const Duration(seconds: 3))).trim();
      } catch (_) {}
      try {
        cpuOut = (await run(cpuWindowCmd, const Duration(seconds: 4))).trim();
      } catch (_) {}
      try {
        iwOut = await run('iwconfig 2>/dev/null', const Duration(seconds: 4));
      } catch (_) {}
      try {
        ifOut = await run('ifconfig', const Duration(seconds: 4));
      } catch (_) {}
    }

    // wstalist — نحفظه أوّلاً للاستعمال في الـstations lookup (المكرّر السابق)
    List<Map<String, dynamic>> stations = const [];
    // قائمة المحطّات قُرئت فعلاً (المراجعة الثانية): wstalist قائمةٌ صالحة — مهلةٌ أو مخرجٌ مقطوع أو JSON تالف ⇒ لا نعرف (لا «لا أحد»)
    var wstaRead = false;
    if (wstaOut.startsWith('[')) {
      _mergeStationsFromWstalist(parsed, wstaOut);
      try {
        final parsedJson = json.decode(wstaOut);
        if (parsedJson is List) {
          stations = parsedJson
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList();
          wstaRead = true;
        }
      } catch (_) {}
    }

    // uptime
    if (parsed['uptime'] == null && uptimeOut.isNotEmpty) {
      parsed['uptime'] = uptimeOut.split(' ').first;
    }

    // المعالج: انشغاله في الثانية الهادئة كما عدّه الجهاز نفسه — وإن تعذّر القياس فنسبة الجهاز (`cpuUsage` ثمّ `cpuload`)،
    // وإلّا «—». واحدةٌ فقط تعود إلى الخريطة: لا يسبق رقمُ ثانيةِ مصافحتنا قياسَنا.
    // ⛔ لا `/proc/loadavg` بعد اليوم: متوسّط الحِمل ليس نسبة معالج ([UbntStats.fromMcaStatus]).
    final pct = cpuPercentFromProcStat(cpuOut);
    if (pct != null) {
      parsed[UbntStats.cpuMeasuredKey] = '$pct';
    } else if (UbntStats.cpuPercentOf(reportedCpuUsage) != null) {
      parsed['cpuUsage'] = reportedCpuUsage!;
    } else if (reportedCpuload != null) {
      parsed['cpuload'] = reportedCpuload;
    }

    // iwconfig
    if (iwOut.isNotEmpty) _enrichFromIwconfig(iwOut, parsed);

    // ifconfig
    List<Map<String, String>> ifaceRaws = const [];
    if (ifOut.isNotEmpty) {
      ifaceRaws = _parseIfconfig(ifOut);
    }

    // link speed لكل ether — نجرّب عدّة مصادر (تختلف بين إصدارات airOS):
    //   1. /sys/class/net/eth0/speed (Linux حديث)
    //   2. mii-tool (airOS القديم — Atheros)
    //   3. ethtool (لو موجود)
    //   4. mca-status لو فيه wanSpeed
    for (final iface in ifaceRaws) {
      final name = iface['name'] ?? '';
      if (name.isEmpty || !name.startsWith('eth')) continue;

      // 1) /sys/class/net
      try {
        final r = (await run('cat /sys/class/net/$name/speed 2>/dev/null', const Duration(seconds: 2))).trim();
        if (r.isNotEmpty && int.tryParse(r) != null && int.parse(r) > 0) {
          iface['speed'] = r;
          continue;
        }
      } catch (_) {}

      // 2) mii-tool — الأشهر على airOS 5/6 القديم
      try {
        final r = (await run('mii-tool $name 2>/dev/null', const Duration(seconds: 2))).trim();
        // نموذج: "eth0: negotiated 100baseTx-FD flow-control, link ok"
        final m = RegExp(r'(\d+)base').firstMatch(r);
        if (m != null) {
          iface['speed'] = m.group(1)!;
          continue;
        }
      } catch (_) {}

      // 3) ethtool
      try {
        final r = await run('ethtool $name 2>/dev/null', const Duration(seconds: 2));
        // "Speed: 1000Mb/s"
        final m = RegExp(r'Speed:\s*(\d+)').firstMatch(r);
        if (m != null) {
          iface['speed'] = m.group(1)!;
          continue;
        }
      } catch (_) {}
    }

    // fallback: mca-status قد يعرض wanSpeed أو lanSpeed
    if (parsed['wanSpeed'] != null) {
      final s = int.tryParse(parsed['wanSpeed']!);
      if (s != null && s > 0) {
        final eth0 = ifaceRaws.where((i) => i['name'] == 'eth0').toList();
        if (eth0.isNotEmpty && eth0.first['speed'] == null) {
          eth0.first['speed'] = s.toString();
        }
      }
    }

    // wstalist سبق واستخرجناه أعلاه من الـbatched command (stations متغيّر
    // مُعبّأ فوق). لا نُكرّر الأمر — كان يستهلك 4s إضافيّة بلا فائدة.
    return (
      stats: UbntStats.fromMcaStatus(parsed,
          interfaces: ifaceRaws, wstalistStations: stations, stationsRead: wstaRead),
      udapi: null,
    );
  }

  /// mca-dump JSON — للـairFiber والأجهزة الحديثة. نُسطّح لصيغة key=value
  /// بأسماء متوافقة مع _parseMcaStatus عشان نفس الـfactory يشتغل.
  /// airFiber 60 LR بنيته مختلفة — نغطّي عدّة variations.
  static Map<String, String> _flattenMcaDump(String jsonStr) {
    final map = <String, String>{};
    try {
      final data = json.decode(jsonStr);
      if (data is! Map) return map;
      final root = data as Map<String, dynamic>;

      if (kDebugMode) {
        debugPrint('🔵 UBNT mca-dump root keys: ${root.keys.toList()}');
      }

      // host section — الأكثر ثباتاً بين الأجهزة
      final host = (root['host'] as Map?)?.cast<String, dynamic>() ?? const {};
      _set(map, 'deviceName', host['hostname'] ?? host['device_id']);
      _set(
          map, 'firmwareVersion', host['fwversion'] ?? host['firmwareVersion']);
      _set(map, 'platform', host['devmodel'] ?? host['sysid']);
      _set(map, 'uptime', host['uptime']);
      _set(map, 'cpuload', host['cpuload'] ?? host['cpu_load']);
      // درجة الحرارة قد تكون في host أو في مواقع أخرى — نجرّب كلها
      _set(map, 'temperature',
          host['temperature'] ?? host['temp'] ?? root['temperature']);

      // wireless section (airMax/airOS 5-8)
      final w = (root['wireless'] as Map?)?.cast<String, dynamic>();
      if (w != null) {
        if (kDebugMode) debugPrint('🔵 wireless keys: ${w.keys.toList()}');
        _set(map, 'wlanEssid', w['essid'] ?? w['ssid']);
        _set(map, 'wlanMode', w['mode']);
        _set(map, 'wlanSignal', w['signal'] ?? w['rssi']);
        _set(map, 'wlanNoiseFloor', w['noisef'] ?? w['noise']);
        _set(map, 'wlanCcq', w['ccq']);
        _set(map, 'wlanTxRate', w['txrate'] ?? w['tx_rate']);
        _set(map, 'wlanRxRate', w['rxrate'] ?? w['rx_rate']);
        _set(map, 'wlanChan', w['channel']);
        _set(map, 'wlanFrequency', w['frequency'] ?? w['freq']);
        _set(map, 'wlanCenterFreq', w['center1_freq'] ?? w['centerFreq']);
        _set(map, 'wlanDistance', w['distance']);
        _set(map, 'wlanChanWidth', w['chanbw'] ?? w['chwidth']);
      }

      // airFiber-specific: 'radio' section
      final radio = (root['radio'] as Map?)?.cast<String, dynamic>();
      if (radio != null) {
        if (kDebugMode) debugPrint('🔵 radio keys: ${radio.keys.toList()}');
        // نستعمل radio لتكميل ما ينقص من wireless
        map['wlanSignal'] ??=
            (radio['signal'] ?? radio['rxlevel'] ?? radio['rx_level'])
                    ?.toString() ??
                '';
        map['wlanNoiseFloor'] ??=
            (radio['noise'] ?? radio['noise_level'])?.toString() ?? '';
        map['wlanFrequency'] ??=
            (radio['frequency'] ?? radio['freq'])?.toString() ?? '';
        // نحفظ تردّد الراديو منفصلاً (لا بـ??=) حتى لا يطمسه تردّد الراديو
        // الاحتياطيّ ٥ گيگا حين يملأ wlanFrequency على أجهزة الـ60 (AF-60/GigaBeam/Wave).
        _set(map, 'radioFrequency', radio['frequency'] ?? radio['freq']);
        // معدّلات النقل في radio.link_capacity أو radio.tx_capacity
        map['wlanTxRate'] ??=
            (radio['tx_capacity'] ?? radio['tx_rate'])?.toString() ?? '';
        map['wlanRxRate'] ??=
            (radio['rx_capacity'] ?? radio['rx_rate'])?.toString() ?? '';
        map['temperature'] ??=
            (radio['temperature'] ?? radio['temp'])?.toString() ?? '';
      }

      // airFiber 60: قد يكون فيه 'link' section
      final link = (root['link'] as Map?)?.cast<String, dynamic>();
      if (link != null) {
        if (kDebugMode) debugPrint('🔵 link keys: ${link.keys.toList()}');
        map['wlanTxRate'] ??=
            (link['tx_capacity'] ?? link['capacity'])?.toString() ?? '';
        map['wlanRxRate'] ??= (link['rx_capacity'])?.toString() ?? '';
      }

      // إزالة أي قيم فارغة
      map.removeWhere((k, v) => v.isEmpty);

      // stations: قد تكون في wireless.sta أو root.stations أو root.remote (airFiber)
      List sta = const [];
      if (w?['sta'] is List) {
        sta = w!['sta'] as List;
      } else if (root['stations'] is List) {
        sta = root['stations'] as List;
      } else if (root['peers'] is List) {
        sta = root['peers'] as List;
      }
      // القائمة نفسها وصلت (ولو فارغة) — فراغها «لا أحد» صادقة ([UbntStats.stationsRead])
      if (w?['sta'] is List || root['stations'] is List || root['peers'] is List) map[UbntStats.staListKey] = '1';
      // airFiber remote peer
      final remote = (root['remote'] as Map?)?.cast<String, dynamic>();
      if (sta.isEmpty && remote != null) sta = [remote];

      for (int i = 0; i < sta.length; i++) {
        final s = sta[i];
        if (s is! Map) continue;
        final j = s.cast<String, dynamic>();
        final idx = i + 1;
        _set(map, 'station${idx}_mac',
            j['mac'] ?? j['mac_addr'] ?? j['mac_address']);
        _set(map, 'station${idx}_ip', j['lastip'] ?? j['ip'] ?? j['address']);
        _set(map, 'station${idx}_name',
            j['name'] ?? j['hostname'] ?? j['device_name']);
        _set(map, 'station${idx}_signal',
            j['signal'] ?? j['rssi'] ?? j['rx_level']);
        _set(map, 'station${idx}_noise', j['noisefloor'] ?? j['noise']);
        _set(map, 'station${idx}_ccq', j['ccq']);
        // tx/rx قد تكون بـKbps أو Mbps — نتركها كما هي والـUI يعرضها
        _set(map, 'station${idx}_tx',
            j['tx'] ?? j['tx_rate'] ?? j['tx_capacity']);
        _set(map, 'station${idx}_rx',
            j['rx'] ?? j['rx_rate'] ?? j['rx_capacity']);
        _set(map, 'station${idx}_uptime', j['uptime'] ?? j['conn_time']);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('❌ mca-dump flatten error: $e');
    }
    return map;
  }

  /// دمج JSON من af-status (airFiber-specific) لتكميل ما ينقص في mca-dump
  static void _mergeFromJson(Map<String, String> map, String jsonStr) {
    try {
      final data = json.decode(jsonStr);
      if (data is! Map) return;
      final root = data as Map<String, dynamic>;
      if (kDebugMode) {
        debugPrint('🔵 af-status root keys: ${root.keys.toList()}');
      }

      // airFiber structure: radio/local/remote/link
      final local = (root['local'] as Map?)?.cast<String, dynamic>();
      if (local != null) {
        if (kDebugMode) {
          debugPrint('🔵 af-status.local keys: ${local.keys.toList()}');
        }
        map['wlanSignal'] ??= _asStr(
            local['rf']?['rxlevel'] ?? local['signal'] ?? local['rx_level']);
        map['wlanNoiseFloor'] ??=
            _asStr(local['rf']?['noise'] ?? local['noise']);
        map['temperature'] ??= _asStr(local['temperature'] ?? local['temp']);
      }
      final remote = (root['remote'] as Map?)?.cast<String, dynamic>();
      if (remote != null) {
        if (kDebugMode) {
          debugPrint('🔵 af-status.remote keys: ${remote.keys.toList()}');
        }
        // remote peer — لو ما فيه station من مكان آخر، نضيفه
        if (map['station1_mac'] == null) {
          _set(map, 'station1_mac', remote['mac']);
          _set(map, 'station1_ip', remote['ip']);
          _set(map, 'station1_name',
              remote['hostname'] ?? remote['device_name']);
          _set(map, 'station1_signal',
              remote['rf']?['rxlevel'] ?? remote['signal']);
          _set(map, 'station1_noise', remote['rf']?['noise']);
        }
      }
      final link = (root['link'] as Map?)?.cast<String, dynamic>();
      if (link != null) {
        if (kDebugMode) {
          debugPrint('🔵 af-status.link keys: ${link.keys.toList()}');
        }
        map['wlanTxRate'] ??= _asStr(link['tx_capacity'] ?? link['capacity']);
        map['wlanRxRate'] ??= _asStr(link['rx_capacity']);
      }
      final radio = (root['radio'] as Map?)?.cast<String, dynamic>();
      if (radio != null) {
        if (kDebugMode) {
          debugPrint('🔵 af-status.radio keys: ${radio.keys.toList()}');
        }
        map['wlanFrequency'] ??= _asStr(radio['frequency']);
        _set(map, 'radioFrequency', radio['frequency']);
      }
      map.removeWhere((k, v) => v.isEmpty);
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ af-status parse failed: $e');
    }
  }

  /// دمج stations من wstalist JSON — يدعم airMax و airFiber 60.
  /// airFiber 60 يستعمل prs_sta nested object فيه signal + capacity + snr.
  static void _mergeStationsFromWstalist(
      Map<String, String> map, String jsonStr) {
    try {
      final data = json.decode(jsonStr);
      // Debug: نطبع أسماء fields لأوّل station — يساعدنا نضبط CCQ للـAC
      if (kDebugMode && data is List && data.isNotEmpty && data[0] is Map) {
        final first = (data[0] as Map).cast<String, dynamic>();
        debugPrint('🔵 [wstalist] first station keys: ${first.keys.toList()}');
        if (first['airmax'] is Map) {
          debugPrint('🔵 [wstalist] airmax keys: '
              '${(first['airmax'] as Map).keys.toList()}');
          debugPrint('🔵 [wstalist] airmax full: ${first['airmax']}');
        }
      }
      if (data is! List) return;
      for (int i = 0; i < data.length; i++) {
        final s = data[i];
        if (s is! Map) continue;
        final j = s.cast<String, dynamic>();
        final prs = (j['prs_sta'] as Map?)?.cast<String, dynamic>();
        final idx = i + 1;

        _set(map, 'station${idx}_mac', j['mac']);
        _set(map, 'station${idx}_ip', j['lastip'] ?? j['ip']);
        _set(map, 'station${idx}_name', j['name'] ?? j['hostname']);
        _set(map, 'station${idx}_uptime', j['uptime'] ?? prs?['uptime']);

        // Signal: airFiber → prs_sta.rssi_data (-54)، airMax → j['signal']
        final signal = prs?['rssi_data'] ?? j['signal'] ?? j['rssi'];
        _set(map, 'station${idx}_signal', signal);

        // Noise
        _set(map, 'station${idx}_noise', j['noisefloor'] ?? j['noise']);

        // SNR (airFiber يعطيه صراحة، airMax نحسبه من signal-noise)
        _set(map, 'station${idx}_snr', prs?['snr']);

        // CCQ (airMax فقط، airFiber ما فيه) — أسماء متعدّدة حسب إصدار airOS:
        //   XM (5/6):  s['ccq']                = 95
        //   AC (7+):   s['airmax']['ccq']      = 95
        //              أو ['airmax']['quality']  (بعض AC firmware)
        //              أو ['airmax']['priority']
        //              أو top-level s['quality']
        //   airOS 8:   s['tx']['ccq']، s['rx']['ccq']
        dynamic ccqVal = j['ccq'] ?? j['quality'];
        if (ccqVal == null || _n(ccqVal) == 0) {
          final airmax = j['airmax'];
          if (airmax is Map) {
            ccqVal = airmax['ccq'] ?? airmax['quality'] ?? airmax['priority'];
          }
        }
        if (ccqVal == null || _n(ccqVal) == 0) {
          final txMap = j['tx'];
          if (txMap is Map) ccqVal = txMap['ccq'];
        }
        if (ccqVal == null || _n(ccqVal) == 0) {
          final rxMap = j['rx'];
          if (rxMap is Map) ccqVal = rxMap['ccq'];
        }
        if (ccqVal != null) _set(map, 'station${idx}_ccq', ccqVal);

        // tx/rx — الأولوية:
        //   1. prs_sta.dl_capacity/ul_capacity (airFiber، Kbps)
        //   2. prs_sta.tx_mcs/rx_mcs (airFiber MCS index)
        //   3. j['tx']/j['rx'] direct (airMax)
        //   4. j['tx']['rate'] nested
        final dlCap = prs?['dl_capacity']; // Kbps
        final ulCap = prs?['ul_capacity'];
        if (dlCap != null) {
          // Kbps → Mbps
          _set(map, 'station${idx}_rx', (_n(dlCap) ~/ 1000).toString());
          _set(map, 'station${idx}_rx_capacity', dlCap);
        }
        if (ulCap != null) {
          _set(map, 'station${idx}_tx', (_n(ulCap) ~/ 1000).toString());
          _set(map, 'station${idx}_tx_capacity', ulCap);
        }
        // fallback: direct tx/rx (airMax)
        if (dlCap == null) {
          final rxr = j['rx'];
          if (rxr is Map) {
            _set(map, 'station${idx}_rx', rxr['rate']);
          } else {
            _set(map, 'station${idx}_rx', rxr);
          }
        }
        if (ulCap == null) {
          final txr = j['tx'];
          if (txr is Map) {
            _set(map, 'station${idx}_tx', txr['rate']);
          } else {
            _set(map, 'station${idx}_tx', txr);
          }
        }

        // Distance (airFiber يعطي prs_sta.distance بالأمتار)
        if (prs?['distance'] != null) {
          _set(map, 'station${idx}_distance', prs!['distance']);
        }

        // airFiber 60 — حقول متقدّمة للـPtP link view
        if (prs != null) {
          _set(map, 'station${idx}_tx_mcs', prs['tx_mcs']);
          _set(map, 'station${idx}_rx_mcs', prs['rx_mcs']);
          _set(map, 'station${idx}_link_uptime', prs['uptime']);
          _set(map, 'station${idx}_dl_signal_expect', prs['dl_signal_expect']);
          _set(map, 'station${idx}_ul_signal_expect', prs['ul_signal_expect']);
          _set(map, 'station${idx}_dl_capacity_expect',
              prs['dl_capacity_expect']);
          _set(map, 'station${idx}_ul_capacity_expect',
              prs['ul_capacity_expect']);
          _set(map, 'station${idx}_tx_sector', prs['tx_sector']);
          _set(map, 'station${idx}_rx_sector', prs['rx_sector']);
        }
        // linked_60 = بيان اتّصال 60GHz (airFiber 60 فقط)
        if (j['linked_60'] == true) {
          _set(map, 'station${idx}_linked_60', 'true');
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ wstalist parse failed: $e');
    }
  }

  static String _asStr(dynamic v) {
    if (v == null) return '';
    return v.toString().trim();
  }

  static void _set(Map<String, String> map, String key, dynamic value) {
    if (value == null) return;
    final s = value.toString().trim();
    if (s.isEmpty || s == 'null') return;
    map[key] = s;
  }

  /// مكشوفة للاختبار — العيّنة الحقيقيّة كشفت أنّ السطر الأوّل مضغوط.
  static Map<String, String> parseMcaStatusForTest(String o) =>
      _parseMcaStatus(o);

  /// mca-dump مسطّحاً (للاختبار) — ومعه علامة «القائمة وصلت» ([UbntStats.staListKey]).
  @visibleForTesting
  static Map<String, String> flattenMcaDumpForTest(String json) => _flattenMcaDump(json);

  /// mca-status output: أسطر key=value، بعض القيم متعدّدة (station1_ip=...)
  static Map<String, String> _parseMcaStatus(String output) {
    final map = <String, String>{};
    for (final line in output.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      // ⚠️ السطر الأوّل في `mca-status` **مضغوط بفواصل**:
      //   deviceName=…,deviceId=…,firmwareVersion=…,platform=NanoStation M5,deviceIp=…
      // وقسمةُ السطر على أوّل `=` وحدها تجعله مفتاحاً واحداً قيمتُه
      // الباقي كلّه — فيضيع `platform` وهو الطراز الذي تُطابَق به
      // صورة الجهاز. (بلاغ المستخدم: صور UBNT لا تظهر)
      //
      // القسمة على الفواصل آمنة هنا: كلّ جزء `k=v` ولا قيمة تحوي فاصلة
      // في هذا السطر. والأسطر الأخرى بلا فواصل فتمرّ كما هي.
      for (final part in trimmed.split(',')) {
        final p = part.trim();
        final eq = p.indexOf('=');
        if (eq <= 0) continue;
        final key = p.substring(0, eq).trim();
        final val = p.substring(eq + 1).trim();
        if (key.isEmpty) continue;
        // لا نطمس قيمةً موجودة: بعض المفاتيح تتكرّر عبر الأسطر،
        // والأوّل أدقّ (السطر المضغوط يسبق التفاصيل).
        map.putIfAbsent(key, () => val);
      }
    }
    return map;
  }

  /// iwconfig output فيه معلومات wireless
  /// نموذج:
  ///   ath0    IEEE 802.11an  ESSID:"MyWisp"  Mode:Master
  ///           Frequency:5.180 GHz  Access Point: AA:BB:CC:...
  ///           Bit Rate:270 Mb/s   Tx-Power:25 dBm
  ///           Link Quality=54/70  Signal level=-56 dBm  Noise level=-95 dBm
  static void _enrichFromIwconfig(String output, Map<String, String> map) {
    final essid =
        RegExp(r'ESSID:"?([^"\n]+)"?').firstMatch(output)?.group(1)?.trim();
    if (essid != null && essid.isNotEmpty && map['wlanEssid'] == null) {
      map['wlanEssid'] = essid;
    }
    final mode = RegExp(r'Mode:(\S+)').firstMatch(output)?.group(1)?.trim();
    if (mode != null && map['wlanMode'] == null) {
      map['wlanMode'] = mode;
    }
    final freq =
        RegExp(r'Frequency:([\d.]+)\s*GHz').firstMatch(output)?.group(1);
    if (freq != null && map['wlanFrequency'] == null) {
      // GHz → MHz
      final ghz = double.tryParse(freq);
      if (ghz != null) map['wlanFrequency'] = (ghz * 1000).round().toString();
    }
    final signal = RegExp(r'Signal level=(-?\d+)').firstMatch(output)?.group(1);
    if (signal != null && map['wlanSignal'] == null) {
      map['wlanSignal'] = signal;
    }
    final noise = RegExp(r'Noise level=(-?\d+)').firstMatch(output)?.group(1);
    if (noise != null && map['wlanNoiseFloor'] == null) {
      map['wlanNoiseFloor'] = noise;
    }
    final bitrate =
        RegExp(r'Bit Rate[:=]\s*([\d.]+)\s*Mb/s').firstMatch(output)?.group(1);
    if (bitrate != null) {
      final rate = double.tryParse(bitrate)?.round().toString();
      if (rate != null) {
        if (map['wlanTxRate'] == null) map['wlanTxRate'] = rate;
        if (map['wlanRxRate'] == null) map['wlanRxRate'] = rate;
      }
    }
  }

  /// ifconfig output → list of interface maps مع RX/TX bytes
  /// نموذج (busybox / Linux):
  ///   eth0      Link encap:Ethernet  HWaddr AA:BB:CC:...
  ///             UP BROADCAST RUNNING MULTICAST  MTU:1500  Metric:1
  ///             RX packets:12345 errors:0
  ///             RX bytes:1234567 (1.1 MB)  TX bytes:987654 (964.5 KB)
  static List<Map<String, String>> _parseIfconfig(String output) {
    final result = <Map<String, String>>[];
    // نقسّم على blocks بحيث كل block يبدأ باسم interface في العمود 0
    final lines = output.split('\n');
    Map<String, String>? current;
    for (final line in lines) {
      if (line.isEmpty) continue;
      // interface header (يبدأ بحرف في العمود 0، ليس space)
      if (!line.startsWith(' ') && !line.startsWith('\t')) {
        // نحفظ الـinterface السابق
        if (current != null && current['name'] != null) {
          result.add(current);
        }
        // اسم الـinterface هو أوّل token
        final name = line.split(RegExp(r'\s+')).first;
        current = {'name': name};
        // hwaddr قد يكون في نفس السطر
        final hw =
            RegExp(r'HWaddr\s+([0-9A-Fa-f:]+)').firstMatch(line)?.group(1);
        if (hw != null) current['hwaddr'] = hw;
        // flags
        final up = line.contains('UP') || line.contains('RUNNING');
        current['up'] = up ? 'true' : 'false';
      } else if (current != null) {
        // detail line
        if (current['hwaddr'] == null) {
          final hw = RegExp(r'HWaddr\s+([0-9A-Fa-f:]+)|ether\s+([0-9A-Fa-f:]+)')
              .firstMatch(line);
          if (hw != null) current['hwaddr'] = hw.group(1) ?? hw.group(2) ?? '';
        }
        final rxBytes =
            RegExp(r'RX\s+bytes:(\d+)|RX packets \d+\s+bytes\s+(\d+)')
                .firstMatch(line);
        if (rxBytes != null) {
          current['rx_bytes'] = rxBytes.group(1) ?? rxBytes.group(2) ?? '';
        }
        final txBytes =
            RegExp(r'TX\s+bytes:(\d+)|TX packets \d+\s+bytes\s+(\d+)')
                .firstMatch(line);
        if (txBytes != null) {
          current['tx_bytes'] = txBytes.group(1) ?? txBytes.group(2) ?? '';
        }
        // flags جميعاً في السطر الثاني عادة
        if (line.contains('UP') || line.contains('RUNNING')) {
          current['up'] = 'true';
        }
      }
    }
    if (current != null && current['name'] != null) {
      result.add(current);
    }
    return result;
  }
}

class UbntException implements Exception {
  final String message;
  UbntException(this.message);
  @override
  String toString() => message;
}

// ═══════════════════════════════════════════════════════════
// Models — mca-status parser
// ═══════════════════════════════════════════════════════════

class UbntStats {
  final int apiVersion; // 5 (SSH-based → نعتبرها 5+)
  final UbntHost host;
  final UbntWireless? wireless;
  final List<UbntInterface> interfaces;
  final List<UbntStation> stations;
  // ── airFiber 60 & LR extras ─────────────────────────
  final double? latitude;
  final double? longitude;
  final int? memTotalKb;
  final int? memFreeKb;
  final int? memBuffersKb;
  final String? lanSpeed; // "1000Mbps-Full" — من mca-status لـairFiber

  /// حقائق لا خانة لها في النموذج (airFiber X: تردّد الاستقبال والتعديل والقدرة · Wave: الراديو الاحتياطيّ
  /// والسعة والتعديل…). تُعرض كما هي في لوحات يوبيكويتي وتفصيل البطاقة.
  final List<({String k, String v})> extras;

  /// قائمة المحطّات قُرئت فعلاً — فراغ [stations] «لا أحد» صادقة. wstalist انتهت مهلته أو جاء مقطوعاً/تالفاً (والأمر المجمَّع
  /// وإعادته فشلا) كانت تصل فارغةً كأنّها قُرئت ⇒ «سكتر · سليم» + «ما عليه أحد الآن» (المراجعة الثانية). المبنيّ يدويّاً (اختبار،
  /// udapi الذي يرمي إن لم تُقرأ إحصاءاته) قراءةٌ كاملة.
  final bool stationsRead;

  /// الوصلة مقطوعة كما قرأها الجهاز نفسه: محطّةٌ إشارتها 0 بلا طرفٍ ولا سرعة، أو airFiber حال وصلته ليست operational.
  final bool linkDown;

  /// قراءةٌ بمفاتيح `af*` (airFiber X: AF-2X/3X/4X/5X… · والكلاسيكيّ AF-24/5/11). مسار بياناته في العتاد ولا يمرّ بنواة
  /// لينكس: واجهة `air0` في ifconfig تعدّ ترفك **الإدارة** وحده (AF-4X حقيقيّ ٢٧ أكتوبر: 50 ميغابايت مقابل 10 تيرابايت على
  /// منفذ البيانات `lan*`، وهو أوّل [interfaces] باسم `eth0`). فما يعبر الهواء يُؤخذ من منفذ البيانات لا منها
  /// ([TowerReading.fromProbe]).
  final bool airFiberX;

  /// اسم منفذ بيانات airFiber X في [interfaces] حين قُرئ عدّاداه (`lanRxBytes`/`lanTxBytes`) — null: الجهاز لم يقلهما، فلا
  /// مصدر ترفك له (و`eth0` عندها منفذ الإدارة المطفأ بعدّادَيه الصفريَّين — صفرٌ لا يُعرض رقماً).
  final String? afDataPort;

  const UbntStats({
    this.apiVersion = 5,
    required this.host,
    this.wireless,
    this.interfaces = const [],
    this.stations = const [],
    this.latitude,
    this.longitude,
    this.memTotalKb,
    this.memFreeKb,
    this.memBuffersKb,
    this.lanSpeed,
    this.extras = const [],
    this.stationsRead = true,
    this.linkDown = false,
    this.airFiberX = false,
    this.afDataPort,
  });

  /// مفتاحٌ داخليّ في خريطة mca-dump المسطّحة: الجهاز أعاد قائمة محطّاته (ولو فارغة).
  static const staListKey = '_staList';

  /// مفتاحٌ داخليّ: نسبة المعالج كما قسناها من `/proc/stat` ([UbntApi.cpuPercentFromProcStat]).
  static const cpuMeasuredKey = '_cpuMeasured';

  /// قيمةٌ نصّيّة ⇒ نسبةٌ صحيحة 0–100، أو null (غائبة · غير رقم · خارج المدى) — لا صفر بديلاً عن المجهول.
  static int? cpuPercentOf(String? v) {
    final d = double.tryParse((v ?? '').trim());
    if (d == null || d.isNaN || d < 0 || d > 100.5) return null;
    return d.round().clamp(0, 100);
  }

  // 2026-08-18: أقواس صريحة — `??` أدنى precedence من `||` فالكود الأصلي
  // كان يقرأ: `contains('ap') ?? (false || contains('master'))` → الـfallback
  // ما يعمل إلا لو wireless == null (مستحيل — الـgetters عبر ?.).
  bool get isAp {
    final m = wireless?.mode.toLowerCase();
    if (m == null) return false;
    return m.contains('ap') || m.contains('master');
  }

  /// «معدّل CCQ» للسكتر (١٥ ديسمبر): ما يحسبه جهاز البثّ نفسه (متوسّط CCQ مشتركيه موزوناً بترافيكهم) — للبثّ وحده؛
  /// AC وairFiber لا CCQ لهما ⇒ null (لا تقدير من السعة ولا من أوّل محطّة).
  int? get sectorCcq {
    final v = wireless?.apCcq ?? 0;
    return isAp && v > 0 ? v : null;
  }

  bool get isStation {
    final m = wireless?.mode.toLowerCase();
    if (m == null) return false;
    return m.contains('sta') || m.contains('managed');
  }

  /// airFiber 60 (GP/LR) · GigaBeam LR · Wave — عبر الطراز أو linked_60 أو تردّد ≥ 50000.
  bool get isAirFiber60 {
    final model = host.devmodel.toLowerCase();
    if (model.contains('airfiber 60') ||
        model.contains('af-60') ||
        model.contains('gigabeam') ||
        model.contains('wave')) {
      return true;
    }
    if ((wireless?.frequency ?? 0) >= 50000) return true;
    return stations.any((s) => s.isLinked60);
  }

  /// نسبة الذاكرة المُستعملة (%)
  double? get memUsedPercent {
    final total = memTotalKb ?? 0;
    if (total <= 0) return null;
    final free = memFreeKb ?? 0;
    final buffers = memBuffersKb ?? 0;
    final used = total - free - buffers;
    if (used < 0) return 0;
    return (used / total * 100).clamp(0, 100);
  }

  /// كمية الرام المُستعملة بالميجابايت
  int? get memUsedMb {
    final total = memTotalKb ?? 0;
    if (total <= 0) return null;
    final free = memFreeKb ?? 0;
    final buffers = memBuffersKb ?? 0;
    return ((total - free - buffers) / 1024).round();
  }

  /// كمية الرام الكلّيّة بالميجابايت
  int? get memTotalMb {
    final t = memTotalKb ?? 0;
    return t > 0 ? (t / 1024).round() : null;
  }

  /// هل الإحداثيّات مُعرَّفة (غير 0,0)؟
  bool get hasLocation =>
      (latitude != null && latitude != 0) ||
      (longitude != null && longitude != 0);

  /// يبني من mca-status output map + interfaces + wstalist stations (اختياريّان)
  factory UbntStats.fromMcaStatus(
    Map<String, String> m, {
    List<Map<String, String>> interfaces = const [],
    List<Map<String, dynamic>> wstalistStations = const [],
    bool stationsRead = true,
  }) {
    // mca-status keys شائعة (تختلف قليلاً حسب الإصدار):
    // deviceId, firmwareVersion, deviceName, uptime,
    // cpuLoadAvg, temperature, memTotal, memFree, memBuffers, memCached,
    // wlanRxRate, wlanTxRate, wlanSignal, wlanNoiseFloor,
    // wlanChan, wlanChanWidth, wlanEssid, wlanMode, wlanFrequency, wlanCcq,
    // wlanConnections, wlanTxPower
    // + إذا AP: station1_mac, station1_signal, station1_ccq, station1_ip, ...

    // المعالج (٢٢ نوفمبر — المالك: «الـcpu الوهمي»، Rocket M5 «85٪» أحمر): نسبةٌ حقيقيّة وحدها، وإلّا null («—») لا صفر.
    // الترتيب (١٤ ديسمبر): ما قسناه من /proc/stat في ثانيةٍ هادئة ([cpuMeasuredKey]) ⇒ ما يسمّيه الجهاز نسبة معالج
    // (`cpuUsage` — mca-status: ثانيةٌ مضت قبل أن يُسأل، وهي ثانية مصافحة SSH حين نسأله فور الدخول) ⇒ `cpuload`
    // (mca-dump/الواجهة). القياس أوّلاً لأنّه بمعادلة الجهاز نفسها في ثانيةٍ لا نحمّله فيها شيئاً.
    // ⛔ متوسّط الحِمل (`loadavg` · `cpuLoadAvg` · /proc/loadavg) **ليس** نسبة معالج: عدد المهامّ الجاهزة والعالقة في
    // الانتظار، وairOS يبقيه قرب 1 ومعالجه شبه خامل — فكان «0.85 × 100» يظهر «85٪» ويطلق تنبيه «المعالج» كاذباً. والجهاز
    // نفسه يفضحه: خرج airFiber 60 GP الحقيقيّ يحمل `cpuUsage=12.5` بجانب `loadavg=54`.
    final cpuValue =
        cpuPercentOf(m[cpuMeasuredKey]) ?? cpuPercentOf(m['cpuUsage']) ?? cpuPercentOf(m['cpuload']);

    final host = UbntHost(
      hostname: m['deviceName'] ?? m['hostname'] ?? m['essid'] ?? '',
      devmodel: m['platform'] ?? m['deviceId'] ?? '',
      fwversion: m['firmwareVersion'] ?? m['fwVersion'] ?? '',
      uptime: _n(m['uptime']),
      cpuload: cpuValue,
      temperature: _n(m['temperature']),
    );

    // Wireless:
    // - airMax/airOS: wlanSignal/wlanEssid/wlanTxRate...
    // - airFiber 60 GP: signal/essid/wlanTxRate=0 (real rates from wstalist.prs_sta)
    // نتقبّل essid من أي مصدر
    final essid = m['wlanEssid'] ?? m['essid'] ?? '';
    UbntWireless? wireless;
    if (essid.isNotEmpty ||
        m.containsKey('wlanSignal') ||
        m.containsKey('signal')) {
      // signal الرئيسي: airFiber يعطي signal=-93 (WLAN إدارة) والحقيقي في prs_sta
      // نُفضّل signal من station لو موجود بقيمة معقولة
      int signal = _n(m['wlanSignal']);
      if (signal == 0 || signal == -93) {
        // fallback لـstation1 لو mca-status ما جاب signal معقول
        final stSig = _n(m['station1_signal']);
        if (stSig != 0 && stSig > -95) signal = stSig;
      }
      if (signal == 0) signal = _n(m['signal']);

      // rates: airFiber يعطي 0 في mca-status، الحقيقي في station.prs_sta.capacity
      int txRate = _n(m['wlanTxRate']);
      int rxRate = _n(m['wlanRxRate']);
      if (txRate == 0) {
        txRate = _n(m['station1_tx_capacity']) ~/ 1000; // Kbps → Mbps
      }
      if (rxRate == 0) rxRate = _n(m['station1_rx_capacity']) ~/ 1000;

      // «معدّل CCQ» للبثّ (١٥ ديسمبر): مفاتيح الجهاز نفسه وحدها — لا station1_ccq ولا تقدير السعة (AC لا CCQ له أصلاً).
      // قيس حيّاً: NanoStation M5 ‏XM 6.1.7 بثلاثة مشتركين ccq=989 (98.9) ومشتركوه [98,98,99] — موزونٌ بالترافيك 98.7.
      var apCcq = 0;
      for (final k in const ['wlanCcq', 'ccq', 'wlanTxCcq', 'tx_ccq']) {
        final v = _n(m[k]);
        if (v > 0) {
          apCcq = v;
          break;
        }
      }
      if (apCcq > 100 && apCcq <= 1000) apCcq = (apCcq / 10).round();
      if (apCcq > 100) apCcq = 0;

      // CCQ: أسماء متعدّدة في mca-status حسب الإصدار
      int ccq = _n(m['wlanCcq']);
      if (ccq == 0) ccq = _n(m['ccq']);
      if (ccq == 0) ccq = _n(m['wlanTxCcq']);
      if (ccq == 0) ccq = _n(m['tx_ccq']);
      if (ccq == 0) ccq = _n(m['station1_ccq']);
      // AC firmware ما يعطي wlanCcq، لكن يعطي wlanDownlinkCapacity + wlanTxRate.
      // نحسب quality% من ratio: (currentRate / maxCapacity) * 100
      // مثال: TxRate=138 Mbps، DownlinkCapacity=106700 Kbps=106.7 Mbps
      //   ratio = min(138/106.7, 1.0) = 1.0 → 100%
      // ratio أقلّ من 100% يعني الجهاز مو يستغلّ السعة الكاملة → quality أقلّ.
      if (ccq == 0) {
        final txRateKbps =
            ((double.tryParse(m['wlanTxRate'] ?? '0') ?? 0) * 1000).round();
        final dlCapKbps = _n(m['wlanDownlinkCapacity']);
        if (txRateKbps > 0 && dlCapKbps > 0) {
          ccq = ((txRateKbps / dlCapKbps) * 100).clamp(0, 100).round();
        }
      }
      // بعض إصدارات airOS ترجع CCQ ×10 (مثل 961 يعني 96.1%)
      if (ccq > 100 && ccq <= 1000) ccq = (ccq / 10).round();
      if (ccq > 100) ccq = 100;

      wireless = UbntWireless(
        essid: essid,
        mode: _normalizeMode(m['wlanMode'] ?? m['wlanOpmode'] ?? ''),
        signal: signal,
        noise: _n(m['wlanNoiseFloor']) != 0
            ? _n(m['wlanNoiseFloor'])
            : _n(m['noise']),
        // explicit SNR من station لو موجود (airFiber 60 يعطي prs_sta.snr)
        explicitSnr: _n(m['station1_snr']),
        ccq: ccq,
        apCcq: apCcq,
        txRate: txRate,
        rxRate: rxRate,
        channel: _n(m['wlanChan']),
        frequency: _n(m['wlanFrequency']) != 0
            ? _n(m['wlanFrequency'])
            : _n(m['freq']),
        distance: _n(m['wlanDistance']) != 0
            ? _n(m['wlanDistance'])
            : _n(m['station1_distance']),
        chanbw: _n(m['wlanChanWidth']) != 0
            ? _n(m['wlanChanWidth'])
            : _n(m['chanbw']),
        // mca-status يكتب مركز القناة بجانب تردّدها (قيس على PowerBeam M5 ‏XW 6.3.11: freq=5810 · centerFreq=5820 · chanbw=40)
        centerFreq: _n(m['wlanCenterFreq']) != 0 ? _n(m['wlanCenterFreq']) : _n(m['centerFreq']),
      );
    }

    // ── airFiber X (AF-2X · AF-3X · AF-4X · AF-5X · AF-5XHD · AF-24 …) ─────────────────────────────
    // بلاغ المالك ٢٧ أكتوبر («ال 4x ترفك وايثرات خطا يقره»)، وفُحص على AF-4X حقيقيّ (AF06 v4.1.0): مفاتيحه
    // `af*` و`lan*` لا `wlan*` — فكان التردّد والعرض والسعة والمسافة والوضع صفراً. و`eth0` في Linux منفذ إدارةٍ
    // مطفأ (سرعته 10 وعدّاداته صفر)؛ منفذ البيانات الحقيقيّ في `lanRxBytes/lanTxBytes/lanSpeed/lanPlugged`.
    // و`wstalist` يردّ «Unsupported platform» — الطرف الآخر من `remoteIp/remoteMac`.
    final afx = m.containsKey('afTxfreq') || m.containsKey('afLinkState');
    final afTxCap = _n(m['afTxcapacity']); // bit/s
    final afRxCap = _n(m['afRxcapacity']);
    final extras = <({String k, String v})>[];
    if (afx) {
      final txFreq = _n(m['afTxfreq']);
      final rxFreq = _n(m['afRxfreq']);
      final txBw = _n(m['afTxchanbw']);
      wireless = UbntWireless(
        essid: essid,
        mode: _afMode(m['afOpmode']),
        signal: _n(m['signal']) != 0 ? _n(m['signal']) : (wireless?.signal ?? 0),
        noise: 0,
        ccq: 0,
        txRate: (afTxCap / 1e6).round(),
        rxRate: (afRxCap / 1e6).round(),
        channel: 0,
        frequency: txFreq,
        distance: _n(m['distance']),
        chanbw: txBw,
        centerBased: true,
      );
      if (rxFreq > 0 && rxFreq != txFreq) extras.add((k: 'تردّد الاستقبال', v: '$rxFreq MHz'));
      final rxBw = _n(m['afRxchanbw']);
      if (rxBw > 0 && rxBw != txBw) extras.add((k: 'عرض الاستقبال', v: '$rxBw MHz'));
      if ((m['afTxmodrate'] ?? '').isNotEmpty) extras.add((k: 'التعديل', v: m['afTxmodrate']!));
      if (m['afTxpower'] != null) {
        final eirp = m['afTxpowerEirp'];
        extras.add((k: 'قدرة الإرسال', v: '${m['afTxpower']} dBm${eirp != null ? ' · EIRP $eirp' : ''}'));
      }
      final p0 = m['afRxpower0'];
      final p1 = m['afRxpower1'];
      if (p0 != null || p1 != null) extras.add((k: 'استقبال السلسلتين', v: '${p0 ?? '—'} / ${p1 ?? '—'} dBm'));
      final state = (m['afLinkState'] ?? '').toLowerCase();
      if (state.isNotEmpty) extras.add((k: 'حالة الوصلة', v: state == 'operational' ? 'تعمل' : m['afLinkState']!));
      final duplex = (m['afDuplex'] ?? '').toLowerCase();
      if (duplex.isNotEmpty) {
        extras.add((k: 'نمط الإرسال', v: duplex == 'full' ? 'مزدوج كامل' : (duplex == 'half' ? 'نصف مزدوج' : m['afDuplex']!)));
      }
      if ((m['remoteIp'] ?? '').isNotEmpty) extras.add((k: 'الطرف الآخر', v: m['remoteIp']!));
      if ((m['gpsFixed'] ?? '').isNotEmpty) extras.add((k: 'GPS', v: _n(m['gpsFixed']) > 0 ? 'مثبّت' : 'بلا تثبيت'));
    }

    // Stations: نُفضّل wstalist (JSON — أدقّ وأكمل) على mca-status
    final stations = <UbntStation>[];
    if (wstalistStations.isNotEmpty) {
      // wstalist format:
      // airMax: {"mac":"AA:BB:...", "lastip":"192.168.1.10", "name":"host1",
      //         "signal":-58, "noisefloor":-95, "ccq":100, "tx":150, "rx":135,
      //         "uptime":12345, "tx_bytes":..., "rx_bytes":..., "rssi":58}
      // airFiber 60: نفس المفاتيح + prs_sta nested فيه rssi_data/snr/capacity/mcs
      for (final s in wstalistStations) {
        final remote =
            (s['remote'] as Map?)?.cast<String, dynamic>() ?? const {};
        final prs = (s['prs_sta'] as Map?)?.cast<String, dynamic>();

        // إشارة: airFiber → prs_sta.rssi_data | airMax → s.signal
        final signal = _n(prs?['rssi_data'] ?? s['signal'] ?? s['rssi']);
        // TX signal (كيف العميل يستقبل منّا) — أسماء متعدّدة حسب الإصدار:
        //   airOS 6/8 (wstalist/sta.cgi): s['remote']['signal'] — إشارة جهاز المشترك نفسه كما يقرؤها هو
        //   airOS 5/6:  s['remote_signal'] أو s['ap_signal']
        //   airOS 7+:   s['tx']['signal'] أو s['tx_signal']
        //   airFiber:   prs_sta.dl_signal_expect (متوقّع، أقرب مؤشّر)
        // 🐛 ٨ نوفمبر (المالك مع صورتين لمشتركٍ واحد: كارت جهازه ‎-49 والتنبيه ‎-60): «الإشارة RX هي مو… المفروض بالعكس TX» —
        // remote.signal لم يكن يُقرأ فيُحكم بما يستقبله السكتر (rx) بدل إشارة المشترك؛ ومساءً بنسخة الويندوز («الفحص الشامل»: «يطلع rx
        // وليس الاشاره tx») لأنّ الإصلاح لم يصل فرع الإصدار.
        int txSig = _n(s['remote_signal'] ?? s['ap_signal'] ?? s['tx_signal']);
        if (txSig == 0) txSig = _n(remote['signal']);
        if (txSig > 0) txSig = 0; // إشارةٌ بالـdBm سالبة دائماً — غيرها ليس إشارة (لا رقم مخترع)
        if (txSig == 0 && s['tx'] is Map) {
          txSig = _n((s['tx'] as Map)['signal']);
        }
        // معدّلات: airFiber → prs_sta.capacity Kbps → Mbps
        final dlCap =
            prs?['dl_capacity'] != null ? _n(prs!['dl_capacity']) : null;
        final ulCap =
            prs?['ul_capacity'] != null ? _n(prs!['ul_capacity']) : null;
        final txRateMbps =
            dlCap != null ? (dlCap / 1000).round() : _n(_extractRate(s['tx']));
        final rxRateMbps =
            ulCap != null ? (ulCap / 1000).round() : _n(_extractRate(s['rx']));

        // CCQ من أماكن متعدّدة — نفس منطق _mergeStationsFromWstalist
        // CCQ للـclients — أسماء متعدّدة حسب firmware:
        //   XM (5/6):  s['ccq']                      = 95
        //   AC (7+):   s['airmax']['ccq']            = 95
        //              أو s['airmax']['quality']     = 95 (اسم بديل شائع في AC)
        //              أو s['airmax']['priority']    = 95 (بعض إصدارات AC)
        //   airOS 8:   s['tx']['ccq']، s['rx']['ccq']
        //   airMax AC: أحياناً quality في top-level
        int ccqValue = _n(s['ccq']);
        if (ccqValue == 0) ccqValue = _n(s['quality']);
        if (ccqValue == 0 && s['airmax'] is Map) {
          final am = s['airmax'] as Map;
          ccqValue = _n(am['ccq']);
          if (ccqValue == 0) ccqValue = _n(am['quality']);
          if (ccqValue == 0) ccqValue = _n(am['priority']);
        }
        if (ccqValue == 0 && s['tx'] is Map) {
          ccqValue = _n((s['tx'] as Map)['ccq']);
        }
        if (ccqValue == 0 && s['rx'] is Map) {
          ccqValue = _n((s['rx'] as Map)['ccq']);
        }
        // بعض إصدارات airOS ترجع CCQ ×10 (961 → 96.1%)
        if (ccqValue > 100 && ccqValue <= 1000) {
          ccqValue = (ccqValue / 10).round();
        }
        if (ccqValue > 100) ccqValue = 100;

        // Debug (مرّة واحدة لأوّل station) — نعرف أسماء fields الحقيقيّة
        if (kDebugMode && ccqValue == 0 && wstalistStations.indexOf(s) == 0) {
          debugPrint('🔵 [ubnt CCQ] first station keys: ${s.keys.toList()}');
          if (s['airmax'] is Map) {
            debugPrint(
                '🔵 [ubnt CCQ] airmax keys: ${(s['airmax'] as Map).keys.toList()}');
          }
        }

        // Hostname resolution — تعقيدات firmware:
        //   - airFiber 60 PtP (station واحد): s['name'] = اسم الـpeer الحقيقي ("pola")
        //   - airMax AC PtMP (stations متعدّدة): s['name'] = ESSID للـAP نفسه!
        //     (كل الـclients يشتركون بنفس القيمة — مضلّل)
        // الحل: نُفضّل s['hostname'] (DHCP hostname الحقيقي).
        //   ثمّ remote.hostname / device_name.
        //   ثمّ s['name'] فقط لو الجهاز single-station (airFiber).
        //   وإلا نتركه null → الـUI يعرض MAC.
        final isSingleStation = wstalistStations.length == 1;
        final hostRaw = _strOrNull(s['hostname']) ??
            _strOrNull(remote['hostname']) ??
            _strOrNull(remote['device_name']) ??
            (isSingleStation ? _strOrNull(s['name']) : null);

        stations.add(UbntStation(
          mac: (s['mac'] ?? '').toString(),
          ip: _strOrNull(s['lastip']) ?? _strOrNull(remote['ip']),
          hostname: hostRaw,
          signal: signal,
          txSignal: txSig,
          noise: _n(s['noisefloor']),
          ccq: ccqValue,
          txRate: txRateMbps,
          rxRate: rxRateMbps,
          connTime: _n(s['uptime'] ?? s['conn_time']),
          explicitSnr: prs?['snr'] != null ? _n(prs!['snr']) : null,
          txMcs: prs?['tx_mcs'] != null ? _n(prs!['tx_mcs']) : null,
          rxMcs: prs?['rx_mcs'] != null ? _n(prs!['rx_mcs']) : null,
          distanceMeters:
              prs?['distance'] != null ? _n(prs!['distance']) : null,
          linkUptimeSec: prs?['uptime'] != null ? _n(prs!['uptime']) : null,
          dlSignalExpect: prs?['dl_signal_expect'] != null
              ? _n(prs!['dl_signal_expect'])
              : null,
          ulSignalExpect: prs?['ul_signal_expect'] != null
              ? _n(prs!['ul_signal_expect'])
              : null,
          dlCapacityKbps: dlCap,
          ulCapacityKbps: ulCap,
          dlCapacityExpectKbps: prs?['dl_capacity_expect'] != null
              ? _n(prs!['dl_capacity_expect'])
              : null,
          ulCapacityExpectKbps: prs?['ul_capacity_expect'] != null
              ? _n(prs!['ul_capacity_expect'])
              : null,
          txSector: prs?['tx_sector'] != null ? _n(prs!['tx_sector']) : null,
          rxSector: prs?['rx_sector'] != null ? _n(prs!['rx_sector']) : null,
          isLinked60: s['linked_60'] == true,
        ));
      }
    } else {
      // fallback: mca-status station1_*, station2_*, ...
      for (int i = 1; i <= 128; i++) {
        final mac = m['station${i}_mac'];
        if (mac == null || mac.isEmpty) break;
        stations.add(UbntStation(
          mac: mac,
          ip: m['station${i}_ip'],
          hostname: m['station${i}_name'] ?? m['station${i}_hostname'],
          signal: _n(m['station${i}_signal']),
          noise: _n(m['station${i}_noise']),
          ccq: _n(m['station${i}_ccq']),
          txRate: _n(m['station${i}_tx']),
          rxRate: _n(m['station${i}_rx']),
          connTime: _n(m['station${i}_uptime']),
        ));
      }
    }

    // ── أجهزة ٦٠ گيگا (AF-60-LR · GigaBeam LR · Wave): الوصلة هي راديو الـ60، لا الاحتياطيّ ٥ گيگا ──
    // حين يكون الاحتياطيّ ٥ شغّالاً يملأ wlanFrequency/wlanSignal (مثلاً 4980 MHz · -89 dBm) فيطمس تردّد الـ60
    // (من قسم radio) وإشارته (من المحطّة). فنعرض للـ60: التردّد من أوّل مصدرٍ ≥ 50000، والإشارة من المحطّة،
    // وننزّل الـ5 «احتياطيّ» بالتفاصيل. الطرف الذي يقرأ الـ60 أصلاً (تردّده ≥ 10000) لا يُمسّ.
    if (!afx && wireless != null) {
      final radioFreq = _n(m['radioFrequency']);
      final mFreq = _n(m['freq']);
      final freqs = <int>[wireless.frequency, radioFreq, mFreq];
      final linked60 = stations.any((s) => s.isLinked60);
      final has60Freq = freqs.any((f) => f >= 50000);
      final model60 = host.devmodel.toLowerCase();
      final is60 = linked60 ||
          has60Freq ||
          model60.contains('af-60') ||
          model60.contains('airfiber 60') ||
          model60.contains('gigabeam') ||
          model60.contains('wave');
      // الاحتياطيّ ٥ گيگا يملأ تردّد الوصلة (< 10000 MHz) على جهاز ٦٠
      final isBackup5 = wireless.frequency > 0 && wireless.frequency < 10000;
      if (is60 && isBackup5) {
        final f60 = freqs.firstWhere((f) => f >= 50000, orElse: () => 0);
        // محطّة الـ60 (prs_sta: rssi_data · snr · السعة · المسافة): linked_60 أوّلاً، ثمّ أوّل محطّةٍ بإشارةٍ سالبة.
        UbntStation? st60;
        for (final s in stations) {
          if (s.isLinked60 && s.signal < 0) {
            st60 = s;
            break;
          }
        }
        st60 ??= stations.where((s) => s.signal < 0).firstOrNull;
        // 🐛 ١٦ نوفمبر (المالك بلقطة MASTER_ZAA2 بعد الإصلاح الأوّل: التردّد 62640 صحيح، و«عرض القناة 80» و«سرعة الربط 585 ·
        // إرسال 780» و«الضجيج ‎-88» بقيت): كلّ أرقام قسم wireless هنا للراديو الاحتياطيّ ٥ — 80 MHz لا وجود له على الـ60
        // (قنواته 2160)، و585/780 سرعتا 802.11ac بعرض 80 واثنين، والضجيج ‎-88 ضجيج الـ٥. فتنزل كلّها لسطر الاحتياطيّ،
        // وخانات الوصلة من الـ60 وحده: التردّد (radio)، والإشارة والـSNR والسعة والمسافة (المحطّة). ما لا يُقرأ للـ60 «—».
        final b = wireless;
        final rate5 = b.rxRate > 0 ? b.rxRate : b.txRate;
        extras.add((
          k: 'الراديو الاحتياطيّ (٥ غيغا)',
          v: [
            '${b.frequency} MHz',
            if (b.signal < 0) '${b.signal} dBm',
            if (b.chanbw > 0) 'عرض ${b.chanbw} MHz',
            if (rate5 > 0) '$rate5 Mbps',
          ].join(' · '),
        ));
        wireless = UbntWireless(
          essid: b.essid,
          mode: b.mode,
          signal: st60?.signal ?? 0, // لا إشارة الـ٥ مكانها
          noise: 0, // الـ60 بلا ضجيجٍ مقروء — و‎-88 للـ٥
          explicitSnr: st60?.explicitSnr ?? b.explicitSnr,
          ccq: 0, // لا CCQ على الـ60
          txRate: st60?.txRate ?? 0, // سعة الـ60 من prs_sta
          rxRate: st60?.rxRate ?? 0,
          channel: 0,
          frequency: f60, // 62640 (أو «—» إن لم يُكشف) لا 4980
          distance: st60?.distanceMeters ?? b.distance,
          chanbw: b.chanbw >= 1000 ? b.chanbw : 0, // 2160 للـ60؛ ما دون الألف عرض الـ٥
        );
      }
    }

    // Interfaces من ifconfig
    final ifs = interfaces
        .map((raw) {
          final speed = _n(raw['speed']);
          return UbntInterface(
            ifname: raw['name'] ?? '',
            hwaddr: raw['hwaddr'] ?? '',
            enabled: raw['up'] == 'true',
            plugged: raw['up'] == 'true',
            rxBytes: int.tryParse(raw['rx_bytes'] ?? ''),
            txBytes: int.tryParse(raw['tx_bytes'] ?? ''),
            speed: speed > 0 ? speed : null,
          );
        })
        .where((i) => i.ifname.isNotEmpty && i.ifname != 'lo')
        .toList();

    // airFiber X: الطرف الآخر من mca-status، ومنفذ البيانات بدل eth0 الإداريّ المطفأ.
    if (afx && stations.isEmpty && ((m['remoteMac'] ?? '').isNotEmpty || (m['remoteIp'] ?? '').isNotEmpty)) {
      final up = _n(m['wlanUptime']);
      stations.add(UbntStation(
        mac: m['remoteMac'] ?? '',
        ip: m['remoteIp'],
        signal: _n(m['signal']),
        noise: 0,
        ccq: 0,
        txRate: (afTxCap / 1e6).round(),
        rxRate: (afRxCap / 1e6).round(),
        connTime: up,
        distanceMeters: _n(m['distance']) > 0 ? _n(m['distance']) : null,
        linkUptimeSec: up > 0 ? up : null,
        dlCapacityKbps: afTxCap > 0 ? (afTxCap / 1000).round() : null,
        ulCapacityKbps: afRxCap > 0 ? (afRxCap / 1000).round() : null,
      ));
    }
    var ports = ifs;
    String? afDataPort;
    if (afx && (m['lanRxBytes'] != null || m['lanTxBytes'] != null)) {
      afDataPort = 'eth0';
      final speedMatch = RegExp(r'(\d+)').firstMatch(m['lanSpeed'] ?? '');
      final old = ifs.where((i) => i.ifname == 'eth0').firstOrNull;
      ports = [
        UbntInterface(
          ifname: 'eth0',
          hwaddr: old?.hwaddr ?? '',
          enabled: true,
          plugged: (m['lanPlugged'] ?? '1') != '0',
          rxBytes: int.tryParse(m['lanRxBytes'] ?? ''),
          txBytes: int.tryParse(m['lanTxBytes'] ?? ''),
          speed: speedMatch == null ? null : int.tryParse(speedMatch.group(1)!),
          duplex: (m['lanSpeed'] ?? '').toLowerCase().contains('full'),
        ),
        ...ifs.where((i) => i.ifname != 'eth0'),
      ];
    }

    // قائمة المحطّات قُرئت: wstalist (من المنادي)، أو قائمة mca-dump، أو airFiber X (طرفه من mca-status)، أو العدّاد نفسه صفر
    final listed = stationsRead ||
        stations.isNotEmpty ||
        m[staListKey] == '1' ||
        afx ||
        (m['wlanConnections'] != null && _n(m['wlanConnections']) == 0);
    // الوصلة مقطوعة: airFiber بحالٍ غير operational، أو محطّةٌ أعطت إشارتها صفراً بلا طرفٍ ولا سرعة
    final af = (m['afLinkState'] ?? '').trim().toLowerCase();
    final mode = wireless?.mode.toLowerCase() ?? '';
    final sta = mode.contains('sta') || mode.contains('managed');
    final down = (afx && af.isNotEmpty && af != 'operational') ||
        (!afx &&
            sta &&
            wireless != null &&
            (m.containsKey('wlanSignal') || m.containsKey('signal')) &&
            wireless.signal == 0 &&
            wireless.txRate == 0 &&
            wireless.rxRate == 0 &&
            stations.isEmpty);
    return UbntStats(
      host: host,
      wireless: wireless,
      interfaces: ports,
      stations: stations,
      extras: extras,
      stationsRead: listed,
      linkDown: down,
      airFiberX: afx,
      afDataPort: afDataPort,
      latitude: double.tryParse(m['latitude'] ?? ''),
      longitude: double.tryParse(m['longitude'] ?? ''),
      memTotalKb: _n(m['memTotal']) > 0 ? _n(m['memTotal']) : null,
      memFreeKb: _n(m['memFree']) > 0 ? _n(m['memFree']) : null,
      memBuffersKb: _n(m['memBuffers']) > 0 ? _n(m['memBuffers']) : null,
      lanSpeed: _strOrNull(m['lanSpeed']),
    );
  }

  /// helper: بعض airMax يعطي tx/rx كـMap {rate: 150} — نستخرج الـrate فقط
  static dynamic _extractRate(dynamic v) {
    if (v == null) return 0;
    if (v is Map) return v['rate'] ?? 0;
    return v;
  }

  /// airFiber X: `afOpmode=master|slave` ⇒ الصيغة الموحّدة (وصلة PtP دائماً).
  static String _afMode(String? raw) {
    final low = (raw ?? '').toLowerCase();
    if (low == 'master') return 'ap-ptp';
    if (low == 'slave') return 'sta-ptp';
    return raw ?? '';
  }

  static String _normalizeMode(String raw) {
    final low = raw.toLowerCase();
    // mca-status: "master" = AP، "managed"/"station" = STA
    // نحوّل لصيغة موحّدة مثل airOS 8: ap-ptp/sta-ptp/ap-ptmp/sta-ptmp
    if (low.contains('master') || low.contains('ap')) return 'ap-ptmp';
    if (low.contains('managed') ||
        low.contains('station') ||
        low.contains('sta')) {
      return 'sta-ptp';
    }
    return raw;
  }
}

class UbntHost {
  final String hostname;
  final String devmodel;
  final String fwversion;
  final int uptime;

  /// انشغال المعالج ٪ — null: لم يُقرأ (يُعرض «—»؛ لا صفر ولا متوسّط حِمل — [UbntStats.fromMcaStatus]).
  final int? cpuload;
  final int temperature;

  const UbntHost({
    required this.hostname,
    required this.devmodel,
    required this.fwversion,
    required this.uptime,
    required this.cpuload,
    required this.temperature,
  });
}

class UbntWireless {
  final String essid;
  final String mode;
  final int signal;
  final int noise; // 0 = غير متوفّر (airFiber 60GHz)
  final int explicitSnr; // من station.prs_sta.snr (0 = غير متوفّر)
  final int ccq; // 0 = غير متوفّر

  /// «معدّل CCQ» لجهاز البثّ كما يحسبه هو (mca-status ‏ccq/wlanCcq) — 0 = لا يعطيه (AC، airFiber).
  final int apCcq;
  final int txRate;
  final int rxRate;
  final int channel;
  final int frequency;
  final int distance;
  final int chanbw;

  /// مركز القناة MHz كما يكتبه الجهاز (mca-status ‏centerFreq) — 0 = لم يُعطِه. به تُعرف حافّتا عرض ٤٠ فأكثر ([radioBand]).
  final int centerFreq;

  /// [frequency] نفسه مركز القناة لا قناة تحكّم (airFiber X، والجيل الثالث Wave/LTU).
  final bool centerBased;

  const UbntWireless({
    required this.essid,
    required this.mode,
    required this.signal,
    required this.noise,
    this.explicitSnr = 0,
    required this.ccq,
    this.apCcq = 0,
    required this.txRate,
    required this.rxRate,
    required this.channel,
    required this.frequency,
    required this.distance,
    required this.chanbw,
    this.centerFreq = 0,
    this.centerBased = false,
  });

  /// النطاق الذي يشغله الراديو («تشابك التردّدات»، ٢٠ ديسمبر) — null بلا تردّدٍ أو عرضٍ مقروء. 60 GHz قناتها 2160 حول
  /// تردّدها؛ وما دونها بمركزه إن عُرف، وإلّا قناة تحكّمٍ اتّجاه امتدادها مجهول ([RadioBand.fromUbnt]).
  RadioBand? get radioBand {
    if (frequency <= 0) return null;
    if (frequency >= 10000) return RadioBand.centered(frequency, chanbw >= 1000 ? chanbw : 2160);
    if (chanbw <= 0) return null;
    if (centerBased) return RadioBand.centered(frequency, chanbw);
    return RadioBand.fromUbnt(freq: frequency, centerFreq: centerFreq, chanbw: chanbw);
  }

  /// SNR — يُفضّل explicit من الجهاز (wstalist prs_sta.snr) على المحسوب
  int? get snr {
    if (explicitSnr > 0) return explicitSnr;
    if (noise != 0 && signal != 0) return (signal - noise).abs();
    return null; // غير متوفّر
  }

  bool get hasNoise => noise != 0;
  bool get hasCcq => ccq != 0;

  /// dBm → % — mapping خطّي: -95 dBm = 0% | -40 dBm = 100%
  /// مثال: -55 dBm = (40/55)*100 = 72.7%
  double get signalQualityPercent {
    if (signal >= -40) return 100.0;
    if (signal <= -95) return 0.0;
    return ((signal + 95) / 55 * 100).clamp(0.0, 100.0);
  }
}

class UbntInterface {
  final String ifname;
  final String hwaddr;
  final bool enabled;
  final bool plugged;
  final int? rxBytes;
  final int? txBytes;
  final int? speed;
  final bool duplex;

  const UbntInterface({
    required this.ifname,
    required this.hwaddr,
    required this.enabled,
    required this.plugged,
    this.rxBytes,
    this.txBytes,
    this.speed,
    this.duplex = false,
  });
}

class UbntStation {
  final String mac;
  final String? ip;
  final String? hostname;
  final int signal; // RX: كيف الـAP يستقبل من هذا العميل
  final int txSignal; // TX: كيف العميل يستقبل منّا. 0 = غير متوفّر
  final int noise;
  final int ccq;
  final int txRate;
  final int rxRate;
  final int connTime;
  // ── airFiber 60 & LR (PtP link view) ─────────────────
  final int? explicitSnr; // من prs_sta.snr
  final int? txMcs;
  final int? rxMcs;
  final int? distanceMeters; // prs_sta.distance
  final int? linkUptimeSec; // prs_sta.uptime (منفصل عن system uptime)
  final int? dlSignalExpect; // -47 مثلاً
  final int? ulSignalExpect;
  final int? dlCapacityKbps; // 1951000
  final int? ulCapacityKbps;
  final int? dlCapacityExpectKbps;
  final int? ulCapacityExpectKbps;
  final int? txSector;
  final int? rxSector;
  final bool isLinked60;

  const UbntStation({
    required this.mac,
    this.ip,
    this.hostname,
    required this.signal,
    this.txSignal = 0,
    required this.noise,
    required this.ccq,
    required this.txRate,
    required this.rxRate,
    required this.connTime,
    this.explicitSnr,
    this.txMcs,
    this.rxMcs,
    this.distanceMeters,
    this.linkUptimeSec,
    this.dlSignalExpect,
    this.ulSignalExpect,
    this.dlCapacityKbps,
    this.ulCapacityKbps,
    this.dlCapacityExpectKbps,
    this.ulCapacityExpectKbps,
    this.txSector,
    this.rxSector,
    this.isLinked60 = false,
  });

  /// عرض الإشارة بترتيب سكتر/عميل — أوّل رقم = ما يستقبله السكتر من
  /// هذا العميل (الأهمّ لمن يدير الشبكة)، وثاني رقم = ما يستقبله العميل
  /// من السكتر (مؤشّر جودة الوصل من طرف العميل).
  ///
  /// 2026-08-25: قُلبت الترتيب. كان "$txSignal/$signal" — أوّل رقم كان
  /// جهة العميل، وهذا كان مشوّشاً للمدير الذي يشاهد سكتر PtMP ويريد
  /// فوراً معرفة كيف *الجهاز* يستقبل من كل عميل. الآن sector-first.
  ///
  /// ٢٦ نوفمبر: عاد «كيف يستقبلنا/كيف نستقبله» كمايكروتك والبطاقات والبرج والفحص — المالك ٦ نوفمبر: «مفروض تقره الاشارة من
  /// عدنا… او تظهرهن الاثنين»، ثمّ «شوف الاختلاف بالفحص… بجميع الاوضاع» (ترتيبان مختلفان بين لوحتين لنفس المشترك).
  String get signalDisplay {
    if (txSignal != 0) return '$txSignal/$signal';
    return '$signal';
  }

  /// إشارة المشترك عند الوكيل: كيف يستقبلنا أوّلاً، وإلّا ما نستقبله — لونها وأضعفها في كلّ عرض.
  int get agentSignal => txSignal != 0 ? txSignal : signal;

  /// SNR — يُفضّل explicit من prs_sta على المحسوب
  int? get snr {
    if (explicitSnr != null && explicitSnr! > 0) return explicitSnr;
    if (noise != 0 && signal != 0) return (signal - noise).abs();
    return null;
  }

  /// هامش الإشارة عن المتوقّع (dB) — سالب = ضعف عن الأمثل
  int? get signalMargin {
    if (dlSignalExpect == null || signal == 0) return null;
    return signal - dlSignalExpect!;
  }

  /// نسبة استغلال السعة (0-100%) — كم % من max capacity المتوقّع نستعمله
  double? get capacityUtilization {
    final actual = dlCapacityKbps ?? 0;
    final expect = dlCapacityExpectKbps ?? 0;
    if (actual <= 0 || expect <= 0) return null;
    return (actual / expect * 100).clamp(0, 100);
  }

  /// أعلى capacity متوفّرة (Mbps) — نُفضّل dl على ul لو موجود
  int? get capacityMbps {
    final k = dlCapacityKbps ?? ulCapacityKbps ?? 0;
    return k > 0 ? (k / 1000).round() : null;
  }
}

// ── Utilities
String? _strOrNull(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int _n(dynamic v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.toInt();
  final s = v.toString().trim();
  if (s.isEmpty) return 0;
  return int.tryParse(s) ?? (double.tryParse(s)?.toInt() ?? 0);
}

/// جلسة SSH معمَّرة لقياس الترافيك اللحظي على جهاز مشترك.
///
/// ⚠️ **لماذا صنف منفصل ولا نستعمل `UbntApi.fetchStats`**: تلك تفتح
/// جلسة وتُغلقها في كلّ نداء، وتُنفّذ 4-10 أوامر بسقف 8-10 ثوانٍ. عند
/// نبضة كلّ 3 ثوانٍ تعني مصافحة تشفير كاملة كلّ 3 ثوانٍ على معالج CPE
/// ضعيف وظيفته تمرير حزم المشترك — أداة القياس تُفسد ما تقيسه،
/// وتتراكب الدورات لأنّ سقفها أطول من الفاصل.
///
/// هنا: مصافحة **واحدة** لعمر الكارت، ثمّ أمر واحد يتيم في كلّ نبضة.
/// و`/proc/net/dev` لا `ifconfig`: صيغته ثابتة عبر كلّ نوى لينكس —
/// بينما `ifconfig` اختلف بين إصدارات airOS حتّى اضطُرّ المُحلِّل هنا
/// لتغطية صيغتين — وخرجه بضع مئات من البايتات.
class UbntTrafficSession {
  UbntTrafficSession._(this._client, this._socket);

  final SSHClient _client;
  final SSHSocket _socket;
  bool _closed = false;

  static Future<UbntTrafficSession?> open({
    required String ip,
    int port = 22,
    required String user,
    required String pass,
    Duration timeout = const Duration(seconds: 8),
    void Function(bool reached)? onFail,
  }) async {
    SSHClient? client;
    SSHSocket? socket;
    try {
      socket = await DeviceNet.ssh(ip, port, timeout: timeout);
      client = SSHClient(
        socket,
        username: user,
        onPasswordRequest: () => pass,
        onUserInfoRequest: (req) async => req.prompts.map((_) => pass).toList(),
      );
      await client.authenticated.timeout(timeout);
      return UbntTrafficSession._(client, socket);
    } catch (_) {
      // [onFail]: هل فُتح المنفذ أصلاً؟ (true = الجهاز ردّ ورُفض الدخول/المصافحة، false = لم نصله) — من يجرّب اسماً آخر
      // يحتاج هذا الفرق حتى لا ينتظر مهلةً كاملة لكلّ اسمٍ على جهازٍ مقطوع.
      onFail?.call(socket != null);
      // ⚠️ لا نجرّب أسماء مستخدمين احتياطيّة هنا خلافاً لـfetchStats:
      // أربع مصافحات فاشلة كلّ 3 ثوانٍ = 80 محاولة في الدقيقة، وdropbear
      // على airOS يُسجّلها وقد يحظر. فشل واحد صامت أفضل.
      try {
        client?.close();
        socket?.close();
      } catch (_) {}
      return null;
    }
  }

  /// يُنفّذ أمراً واحداً على الجلسة القائمة ويعيد خرجه نصّاً.
  Future<String?> runCommand(String cmd) async {
    if (_closed) return null;
    try {
      return utf8.decode(
        await _client.run(cmd).timeout(const Duration(seconds: 5)),
        allowMalformed: true,
      );
    } catch (_) {
      return null;
    }
  }

  /// مجموع البايتات على واجهات البيانات لحظة القراءة — تراكميّ لا معدّل.
  Future<({int down, int up})?> sample() async {
    if (_closed) return null;
    try {
      final out = utf8.decode(
        await _client
            .run('cat /proc/net/dev')
            .timeout(const Duration(seconds: 4)),
        allowMalformed: true,
      );
      return parseProcNetDev(out);
    } catch (_) {
      return null;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    try {
      _client.close();
      _socket.close();
    } catch (_) {}
  }

  /// يحلّل `/proc/net/dev` ويُرجع **تحميل ورفع المشترك**.
  ///
  /// ⚠️ واجهة واحدة لا مجموع الواجهات — وهذا جوهر الصحّة هنا:
  ///
  /// على CPE جسريّ، ما يدخل من الهواء على `ath0` يخرج على `eth0` إلى
  /// المشترك، والعكس. فجمعُ الواجهتين يجعل مجموع الاستقبال يساوي
  /// مجموع الإرسال **حتماً** — وهو ما ظهر للمستخدم: تحميل ورفع
  /// بالقيمة نفسها دائماً. (بلاغ 2026-08-30)
  ///
  /// والاتّجاه ينقلب بحسب الواجهة:
  /// · `ath0`/`wlan0` تواجه البرج → استقبالها = **تحميل** المشترك.
  /// · `eth0`/`br0` تواجه المشترك → استقبالها = **رفعه** (يرسل إلينا).
  ///
  /// خلط الاثنين يعطي رقمين معقولين تماماً ومقلوبين تماماً.
  static ({int down, int up})? parseProcNetDev(String out) {
    final byIface = <String, ({int rx, int tx})>{};
    for (final line in out.split('\n')) {
      final i = line.indexOf(':');
      if (i <= 0) continue;
      final name = line.substring(0, i).trim().toLowerCase();
      if (!_isDataIface(name)) continue;
      final f = line.substring(i + 1).trim().split(RegExp(r'\s+'));
      if (f.length < 9) continue;
      final r = int.tryParse(f[0]);
      final t = int.tryParse(f[8]);
      if (r == null || t == null) continue;
      byIface[name] = (rx: r, tx: t);
    }
    if (byIface.isEmpty) return null;

    // الأفضليّة للواجهة اللاسلكيّة: هي التي تحمل الحركة الحقيقيّة
    // للمشترك، وقياسها لا يتأثّر بحركة محلّيّة داخل شبكته.
    for (final n in byIface.keys) {
      if (n.startsWith('ath') || n.startsWith('wlan')) {
        final v = byIface[n]!;
        return (down: v.rx, up: v.tx);
      }
    }
    // وإلّا الواجهة السلكيّة — بالاتّجاه **مقلوباً**.
    for (final n in byIface.keys) {
      if (n.startsWith('eth') || n == 'br0') {
        final v = byIface[n]!;
        return (down: v.tx, up: v.rx);
      }
    }
    return null;
  }

  /// واجهات تحمل حركة المشترك. `lo` مستثناة، والواجهات الافتراضيّة
  /// كذلك لأنّها تُضاعف نفس البايتات.
  static bool _isDataIface(String n) =>
      n.startsWith('eth') ||
      n.startsWith('ath') ||
      n.startsWith('wlan') ||
      n == 'br0';
}

extension UbntBoardName on UbntTrafficSession {
  /// طراز الجهاز كما يُبلّغ به airOS.
  ///
  /// ⚠️ `mca-status` أوّلاً لا `/etc/board.info`: الأخير كان تخميناً
  /// لم يُتحقَّق منه، بينما سجلّ جهاز حقيقي (airOS 6.1.7 على XM) يُظهر
  /// أنّ `mca-status` يُخرج `platform=NanoStation M5` صراحةً — وهو
  /// الاسم التجاري الذي تُسمّى به ملفّات الصور.
  ///
  /// و`board.info` يبقى احتياطاً: بعض الإصدارات لا تُخرج `platform`.
  Future<String?> readBoardName() async {
    final mca = await runCommand('mca-status 2>/dev/null');
    final fromMca = _valueOf(mca, const ['platform', 'devmodel']);
    if (fromMca != null) return fromMca;
    final info = await runCommand('cat /etc/board.info 2>/dev/null');
    final fromInfo = _valueOf(info, const ['board.name', 'board.shortname']);
    if (fromInfo != null) return fromInfo;
    // UISP gen3 (Wave · LTU…): لا mca-status ولا board.info — الاسم التجاريّ في /etc/board.json.
    return UbntUdapi.productFromBoardJson(await runCommand('cat /etc/board.json 2>/dev/null'));
  }

  /// أوّل قيمة غير فارغة لأحد المفاتيح، بترتيب الأفضليّة.
  static String? _valueOf(String? out, List<String> keys) {
    if (out == null || out.trim().isEmpty) return null;
    final map = <String, String>{};
    for (final line in out.split(RegExp(r'[\r\n]+'))) {
      // ⚠️ القسمة على الفواصل أوّلاً: السطر الأوّل في `mca-status`
      // مضغوط (`deviceName=…,platform=…,deviceIp=…`)، وقسمُه على أوّل
      // `=` وحده يجعله مفتاحاً واحداً فيضيع `platform`.
      for (final part in line.split(',')) {
        final i = part.indexOf('=');
        if (i <= 0) continue;
        final k = part.substring(0, i).trim().toLowerCase();
        final v = part.substring(i + 1).trim();
        if (k.isNotEmpty && v.isNotEmpty) map.putIfAbsent(k, () => v);
      }
    }
    for (final k in keys) {
      final v = map[k.toLowerCase()];
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }
}
