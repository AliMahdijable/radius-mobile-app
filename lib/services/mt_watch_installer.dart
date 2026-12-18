import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/agent_alerts_mt_api.dart';
import '../api/mikrotik_api.dart';
import '../api/mikrotik_binary_api.dart';
import '../api/routeros_channel.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// مرحلة التثبيت للشاشة: «يقرأ الراوتر…» · «يضيف المراقبة 12/40» · «ينتظر أوّل اتّصال…»
class MtInstallStep {
  const MtInstallStep(this.phase, {this.done = 0, this.total = 0});

  /// read · plan · clean · add · verify · beat
  final String phase;
  final int done;
  final int total;
}

class MtInstallException implements Exception {
  MtInstallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// نتيجة التثبيت: [beat] = وصلت أوّل نبضةٍ منه بعد التثبيت (الإنذار يعمل فعلاً)، وإلّا ثُبّت ولم يتّصل بعد.
class MtInstallResult {
  const MtInstallResult({required this.entries, required this.beat, required this.ros, this.skipped = 0});
  final int entries;
  final bool beat;
  final String ros;
  final int skipped;
}

/// «الإنذار الفوريّ من المايكروتك» — المثبِّت (١٢ ديسمبر). يفتح قناة الراوتر بطريق القراءة نفسه (API ثمّ الويب)، يقرأ إصداره،
/// يطلب الخطّة من الخادم، يحذف مداخل هذه الصفحة القديمة (بادئتها وحدها — لا يمسّ غيرها)، يضيف الجديدة والسكربت والمجدول، يتحقّق
/// من العدد، يُطلق نبضةً فوراً، ويخبر الخادم، ثمّ ينتظر أوّل نبضة.
///
/// جُرِّب الشكل نفسه حرفاً على RouterOS 6.49.24 و7.25.3 حقيقيّين (CHR، ١٢ ديسمبر). SSH لا يكتب بهذه القناة (قراءةٌ وحدها) ⇒
/// التثبيت يطلب خدمة API أو الويب.
class MtWatchInstaller {
  MtWatchInstaller._();

  @visibleForTesting
  static Future<RouterOsChannel> Function({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds})
      openChannel = MikrotikApi.openChannelFor;

  @visibleForTesting
  static Future<MtStatus?> Function() readStatus = AgentAlertsMtApi.status;
  @visibleForTesting
  static Future<({MtSetup? setup, String? message})> Function({required int routerId, required String ros}) requestSetup =
      AgentAlertsMtApi.setup;
  @visibleForTesting
  static Future<bool> Function({required String token, required String ros}) confirmInstalled = AgentAlertsMtApi.installed;
  @visibleForTesting
  static Future<({MtPlan? remove, String? message})> Function() turnOff = AgentAlertsMtApi.off;

  /// انتظار أوّل نبضة: كلّ [beatPoll] حتى [beatWait] (النبضة الفوريّة تصل خلال ثوانٍ؛ والمجدول كلّ دقيقة احتياطاً).
  @visibleForTesting
  static Duration beatWait = const Duration(seconds: 75);
  @visibleForTesting
  static Duration beatPoll = const Duration(seconds: 3);

  static String _why(Object e) {
    final m = e.toString().toLowerCase();
    if (m.contains('permission')) return 'حساب الراوتر لا يملك صلاحيّة الكتابة — استعمل حساباً من مجموعة full أو write';
    if (e is MtInstallException) return e.message;
    if (e is MikrotikException) return e.message;
    if (e is MikrotikBinaryException) return e.message;
    return 'تعذّر الإكمال على الراوتر: $e';
  }

  static Future<RouterOsChannel> _open({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) async {
    if (protocol == 'snmp') throw MtInstallException('التثبيت يحتاج خدمة API أو الويب على الراوتر — SNMP للقراءة وحدها');
    final ch = await openChannel(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    if (ch.via == 'SSH') {
      await ch.close();
      throw MtInstallException('التثبيت يحتاج خدمة API أو الويب على الراوتر (IP ← Services) — SSH هنا للقراءة وحدها');
    }
    return ch;
  }

  /// مداخل هذه الصفحة وسكربتها ومجدولها ⇒ تُحذف (يُطبع كلّ شيءٍ ويُصفّى هنا: الويب لا يعرف استعلامات «?» الـAPI).
  @visibleForTesting
  static Future<int> removeOld(RouterOsChannel ch, MtPlan p) async {
    var n = 0;
    for (final x in await ch.query(['/tool/netwatch/print', '=.proplist=.id,comment'])) {
      final id = x['.id'];
      if (id != null && (x['comment'] ?? '').startsWith(p.netwatchPrefix)) {
        await ch.query(['/tool/netwatch/remove', '=.id=$id']);
        n += 1;
      }
    }
    for (final (menu, name) in [('/system/scheduler', p.schedulerName), ('/system/script', p.scriptName)]) {
      if (!name.startsWith('mysvcs-')) continue;
      for (final x in await ch.query(['$menu/print', '=.proplist=.id,name'])) {
        final id = x['.id'];
        if (id != null && x['name'] == name) {
          await ch.query(['$menu/remove', '=.id=$id']);
          n += 1;
        }
      }
    }
    return n;
  }

  static List<String> _words(String cmd, Map<String, String> attrs) => [cmd, for (final e in attrs.entries) '=${e.key}=${e.value}'];

  /// الخطّة على الراوتر ⇒ عدد مداخل الصفحة بعدها (يجب أن يساوي الخطّة).
  @visibleForTesting
  static Future<int> apply(RouterOsChannel ch, MtPlan p, {void Function(MtInstallStep)? onStep}) async {
    onStep?.call(const MtInstallStep('clean'));
    await removeOld(ch, p);
    var i = 0;
    for (final n in p.netwatch) {
      await ch.query(_words('/tool/netwatch/add', n));
      i += 1;
      onStep?.call(MtInstallStep('add', done: i, total: p.netwatch.length));
    }
    await ch.query(_words('/system/script/add', p.script));
    await ch.query(_words('/system/scheduler/add', p.scheduler));
    onStep?.call(const MtInstallStep('verify'));
    final have = (await ch.query(['/tool/netwatch/print', '=.proplist=comment']))
        .where((x) => (x['comment'] ?? '').startsWith(p.netwatchPrefix))
        .length;
    return have;
  }

  /// نبضةٌ فوراً (لا ينتظر المجدول دقيقة).
  static Future<void> _beatNow(RouterOsChannel ch, MtPlan p) async {
    for (final x in await ch.query(['/system/script/print', '=.proplist=.id,name'])) {
      if (x['name'] == p.scriptName && x['.id'] != null) {
        await ch.query(['/system/script/run', '=.id=${x['.id']}']);
        return;
      }
    }
  }

  static Future<MtInstallResult> install({
    required int routerId,
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    void Function(MtInstallStep)? onStep,
  }) async {
    onStep?.call(const MtInstallStep('read'));
    final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    final started = DateTime.now().millisecondsSinceEpoch;
    MtPlan? plan;
    var touched = false;
    try {
      final res = await ch.query(['/system/resource/print', '=.proplist=version']);
      final ros = res.isEmpty ? '' : (res.first['version'] ?? '');
      if (ros.isEmpty) throw MtInstallException('تعذّر قراءة إصدار الراوتر');
      onStep?.call(const MtInstallStep('plan'));
      final s = await requestSetup(routerId: routerId, ros: ros);
      final setup = s.setup;
      if (setup == null) throw MtInstallException(s.message ?? 'تعذّر الآن — حاول بعد قليل');
      plan = setup.plan;
      touched = true;
      final have = await apply(ch, plan, onStep: onStep);
      if (have != plan.netwatch.length) {
        throw MtInstallException('أُضيف $have من ${plan.netwatch.length} — أعد المحاولة');
      }
      await _beatNow(ch, plan);
      await confirmInstalled(token: setup.token, ros: ros);
      onStep?.call(const MtInstallStep('beat'));
      final beat = await _waitBeat(started);
      return MtInstallResult(entries: have, beat: beat, ros: ros, skipped: setup.skipped);
    } catch (e) {
      // ما أُضيف نصفُه لا يبقى على الراوتر (الرمز الجديد سارٍ بالخادم؛ «فعّل» من جديد يعيده كاملاً)
      if (touched && plan != null) {
        try {
          await removeOld(ch, plan);
        } catch (_) {}
      }
      throw MtInstallException(_why(e));
    } finally {
      await ch.close();
    }
  }

  static Future<bool> _waitBeat(int sinceMs) async {
    final end = DateTime.now().add(beatWait);
    while (DateTime.now().isBefore(end)) {
      final st = await readStatus();
      final hb = st?.router?.lastHbMs;
      if (hb != null && hb >= sinceMs - 5000) return true;
      await Future<void>.delayed(beatPoll);
    }
    return false;
  }

  /// «افحص الربط» (١٧ ديسمبر — من ١٢ راوتراً ثُبّت عليها الإنذار لم يصل خادمَنا إلّا واحد): جلبٌ واحد من الراوتر نفسه لصفحة صحّة
  /// خادمنا (كما تفعل نبضته، لكن بلا on-error فيظهر سببه). ok ⇒ الراوتر يصلنا؛ وإلّا [reason] بكلماتٍ يفهمها الوكيل و[raw] رسالة الراوتر.
  static const reachUrl = 'https://pro.mysvcs.net/api/health';
  static Future<({bool ok, String? reason, String? raw})> checkReach({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
  }) async {
    final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    try {
      final res = await ch.query(['/system/resource/print', '=.proplist=version']);
      final ros = res.isEmpty ? '' : (res.first['version'] ?? '');
      final major = int.tryParse(ros.split('.').first) ?? 7;
      await ch.query(['/tool/fetch', '=url=$reachUrl', major >= 7 ? '=output=none' : '=keep-result=no']);
      return (ok: true, reason: null, raw: null);
    } catch (e) {
      final raw = e is MikrotikException
          ? e.message
          : e is MikrotikBinaryException
              ? e.message
              : '$e';
      return (ok: false, reason: reachWhy(raw), raw: raw);
    } finally {
      await ch.close();
    }
  }

  /// رسالة الراوتر عن الجلب ⇒ السبب وما يُفعل، بكلماتٍ يفهمها الوكيل.
  @visibleForTesting
  static String reachWhy(String raw) {
    final m = raw.toLowerCase();
    // جُرّبت على RouterOS حقيقيّ (١٧ ديسمبر): v7 «failure: resolving error» · v6 «failure: unable to resolve hostname»
    // · كلاهما «failure: connection timeout» حين يُمنع الخروج
    if (m.contains('resolv') || m.contains('dns')) {
      return tl('الراوتر لا يعرف عنوان خادمنا: أضف خادم DNS في IP ← DNS (مثلاً 8.8.8.8) ثمّ افحص من جديد');
    }
    if (m.contains('ssl') || m.contains('tls') || m.contains('certificate') || m.contains('handshake')) {
      return tl('الاتّصال الآمن فشل: اضبط ساعة الراوتر (System ← SNTP Client) أو حدّث RouterOS ثمّ افحص من جديد');
    }
    if (m.contains('timeout') || m.contains('timed out')) {
      return tl('الراوتر نفسه لا يصل الإنترنت: الطريق أو الجدار الناريّ يمنع خروجه — تأكّد أنّ للراوتر طريقاً للإنترنت');
    }
    if (m.contains('refused') || m.contains('unreachable') || m.contains('no route')) {
      return tl('لا طريق من الراوتر إلى الإنترنت: راجع الطريق الافتراضيّ في IP ← Routes');
    }
    // ردٌّ من خادمنا أو من حمايته (كلاودفلير) برمز خطأ: الراوتر وصل — العطل عندنا لا عنده
    if (m.contains('forbidden') || RegExp(r'(status|<)\s*(4\d\d|5\d\d)\b').hasMatch(m) || RegExp(r'\b(403|429|502|503|520|521|522|523|524)\b').hasMatch(m)) {
      return tl('الراوتر وصل خادمَنا لكنّ الحماية رفضت طلبه — أخبر الدعم ليُصلحها من عندنا');
    }
    if (m.contains('permission') || m.contains('not enough')) {
      return tl('حساب الراوتر لا يملك صلاحيّة الجلب: استعمل حساباً من مجموعة full');
    }
    return tl('الراوتر لم يصل خادمنا');
  }

  /// رسالة الجلب تعني أنّ الراوتر نفسه لا يخرج للإنترنت (لا DNS، لا طريق، مهلة، رفض) — لا الاتّصال الآمن ولا الحماية ولا الصلاحيّة.
  /// (١٨ ديسمبر — المالك: «الراوترات كلها مابيها انترنت»: راوترات الأبراج داخليّة تُفحص بعناوينها، فالحلّ الأغلب الراوتر الرئيسيّ.)
  static bool reachNoInternet(String? raw) {
    final m = (raw ?? '').toLowerCase();
    if (m.isEmpty) return false;
    if (m.contains('ssl') || m.contains('tls') || m.contains('certificate') || m.contains('handshake')) return false;
    if (m.contains('forbidden') ||
        RegExp(r'(status|<)\s*(4\d\d|5\d\d)\b').hasMatch(m) ||
        RegExp(r'\b(403|429|502|503|520|521|522|523|524)\b').hasMatch(m)) {
      return false;
    }
    if (m.contains('permission') || m.contains('not enough')) return false;
    return m.contains('resolv') ||
        m.contains('dns') ||
        m.contains('timeout') ||
        m.contains('timed out') ||
        m.contains('refused') ||
        m.contains('unreachable') ||
        m.contains('no route');
  }

  /// الإطفاء: عندنا أوّلاً (الرمز يُبطل فوراً — لا إشعار بعده ولو بقيت المداخل)، ثمّ الحذف من الراوتر. تعذّر الراوتر ⇒ الرسالة تقول
  /// ما يُحذف يدويّاً، والإطفاء عندنا تمّ.
  static Future<({bool ok, String? routerError})> uninstall({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
  }) async {
    final r = await turnOff();
    final rm = r.remove;
    if (rm == null) throw MtInstallException(r.message ?? 'تعذّر الآن — حاول بعد قليل');
    try {
      final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
      try {
        await removeOld(ch, rm);
      } finally {
        await ch.close();
      }
      return (ok: true, routerError: null);
    } catch (e) {
      return (ok: true, routerError: _why(e));
    }
  }
}
