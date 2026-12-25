import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/main_traffic_api.dart';
import '../api/mikrotik_api.dart';
import '../api/mikrotik_binary_api.dart';
import '../api/routeros_channel.dart';
import 'mt_watch_installer.dart' show MtInstallException;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// منفذٌ على السيرفر الرئيسيّ بقراءته الحيّة (بت/ث بين قراءتين).
class MtIface {
  const MtIface({required this.name, this.type, this.running = false, this.disabled = false, this.rxBps, this.txBps, this.defaultRoute = false});
  final String name;
  final String? type;
  final bool running;
  final bool disabled;
  final int? rxBps;
  final int? txBps;

  /// عليه المسار الافتراضيّ (خطّ المزوّد غالباً)
  final bool defaultRoute;

  bool get usable => MainTrafficInstaller.validName(name);
}

class MtIfaceScan {
  const MtIfaceScan({required this.ros, required this.ifaces, this.suggested});
  final String ros;
  final List<MtIface> ifaces;
  final String? suggested;
}

class MtTrafficInstallResult {
  const MtTrafficInstallResult({required this.reached, required this.ros});

  /// وصل أوّل بلاغٍ منه بعد التثبيت (الراوتر يصل خادمنا فعلاً)
  final bool reached;
  final String ros;
}

/// «حركة المرور» — المثبِّت (٢١ ديسمبر). يفتح قناة الراوتر بطريق القراءة نفسه (API ثمّ الويب)، يقرأ منافذه وإصداره، يطلب الخطّة من الخادم،
/// يحذف سكربت هذه الصفحة ومجدولها القديمين (باسمهما وحده — لا يمسّ غيرهما)، يضيف الجديدين، يشغّل السكربت فوراً، يخبر الخادم، ثمّ ينتظر
/// أوّل بلاغ. ما أُضيف نصفُه لا يبقى على الراوتر، والإعداد يُلغى بالخادم (فتعود البطاقة لطلب السيرفر).
/// SSH لا يكتب بهذه القناة (قراءةٌ وحدها) ⇒ التثبيت يطلب خدمة API أو الويب، كـ«الإنذار الفوريّ».
class MainTrafficInstaller {
  MainTrafficInstaller._();

  @visibleForTesting
  static Future<RouterOsChannel> Function({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds})
      openChannel = MikrotikApi.openChannelFor;
  @visibleForTesting
  static Future<MainTrafficStatus?> Function() readStatus = MainTrafficApi.status;
  @visibleForTesting
  static Future<({MtSetupResult? result, String? message})> Function(
      {required int deviceId, required String iface, required String method, String ros}) requestSetup = MainTrafficApi.setup;
  @visibleForTesting
  static Future<bool> Function({required String token, required String ros}) confirmInstalled = MainTrafficApi.installed;
  @visibleForTesting
  static Future<({MtTrafficPlan? remove, String? message})> Function() turnOff = MainTrafficApi.off;

  /// الفاصل بين قراءتي المنافذ (المعدّل الحيّ بشاشة الاختيار)
  @visibleForTesting
  static Duration sampleGap = const Duration(seconds: 2);

  /// انتظار أوّل بلاغ: كلّ [firstPoll] حتى [firstWait] (السكربت يُشغَّل فوراً؛ والمجدول كلّ دقيقة احتياطاً).
  @visibleForTesting
  static Duration firstWait = const Duration(seconds: 75);
  @visibleForTesting
  static Duration firstPoll = const Duration(seconds: 3);

  static final _nameRe = RegExp(r'^[\p{L}\p{N} ._:@/+-]{1,64}$', unicode: true);

  /// كالخادم: اسم المنفذ يدخل السكربت بين علامتي اقتباس — حروفٌ آمنة وحدها.
  static bool validName(String s) => _nameRe.hasMatch(s.trim()) && s.trim().isNotEmpty;

  static String why(Object e) {
    final m = e.toString().toLowerCase();
    if (m.contains('permission') || m.contains('not enough')) {
      return tl('حساب الراوتر لا يملك صلاحيّة الكتابة — استعمل حساباً من مجموعة full أو write');
    }
    if (e is MtInstallException) return e.message;
    if (e is MikrotikException) return e.message;
    if (e is MikrotikBinaryException) return e.message;
    return tl('تعذّر الإكمال على الراوتر: {0}', ['$e']);
  }

  static Future<RouterOsChannel> _open({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) async {
    if (protocol == 'snmp') throw MtInstallException(tl('القراءة والتثبيت يحتاجان خدمة API أو الويب على الراوتر — SNMP لا يكفي هنا'));
    final ch = await openChannel(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    if (ch.via == 'SSH') {
      await ch.close();
      throw MtInstallException(tl('التثبيت يحتاج خدمة API أو الويب على الراوتر (IP ← Services) — SSH هنا للقراءة وحدها'));
    }
    return ch;
  }

  static int? _int(String? s) => s == null ? null : int.tryParse(s.trim());

  /// /ip/route ⇒ منفذ المسار الافتراضيّ: v7 «immediate-gw» (‎10.0.0.1%ether1)، v6 «gateway-status» (‎… reachable via ether1)،
  /// وPPPoE: البوّابة نفسها منفذ (pppoe-out1). مسارٌ معطَّل أو غير فعّال لا يُعدّ.
  @visibleForTesting
  static String? defaultRouteIface(List<Map<String, String>> routes, Set<String> names) {
    for (final r in routes) {
      if ((r['dst-address'] ?? '').trim() != '0.0.0.0/0') continue;
      if (r['disabled'] == 'true' || r['active'] == 'false') continue;
      for (final g in (r['gateway'] ?? '').split(',')) {
        final n = g.trim();
        if (names.contains(n)) return n;
      }
      final ig = r['immediate-gw'] ?? '';
      final p = ig.indexOf('%');
      if (p >= 0) {
        final n = ig.substring(p + 1).trim();
        if (names.contains(n)) return n;
      }
      final m = RegExp(r'reachable via\s+(\S+)').firstMatch(r['gateway-status'] ?? '');
      if (m != null && names.contains(m.group(1))) return m.group(1);
    }
    return null;
  }

  /// قراءتا المنافذ ⇒ القائمة بالمعدّل: المسار الافتراضيّ أوّلاً، ثمّ الأعلى تحميلاً، والمعطَّل آخراً. المقترح: منفذ المسار الافتراضيّ،
  /// وإلّا أعلى منفذٍ يعمل تحميلاً (ليس جسراً — الجسر يحمل ما يحمله خطّ المزوّد نفسه).
  @visibleForTesting
  static MtIfaceScan build(List<Map<String, String>> a, List<Map<String, String>> b, double dtS, List<Map<String, String>> routes, String ros) {
    final before = {for (final x in a) if ((x['name'] ?? '').isNotEmpty) x['name']!: x};
    // منافذ جلسات المشتركين (dynamic) لا تصلح خطَّ مزوّد — تُترك حتى حين تعيدها القناة (الويب لا يعرف الاستعلام)
    final names = {for (final x in b) if ((x['name'] ?? '').isNotEmpty && x['dynamic'] != 'true') x['name']!};
    final dr = defaultRouteIface(routes, names);
    final list = <MtIface>[];
    for (final x in b) {
      final n = x['name'] ?? '';
      if (n.isEmpty || x['dynamic'] == 'true') continue;
      final p = before[n];
      int? rate(String k) {
        final c1 = _int(x[k]);
        final c0 = p == null ? null : _int(p[k]);
        if (c1 == null || c0 == null || c1 < c0 || dtS <= 0) return null;
        return ((c1 - c0) * 8 / dtS).round();
      }

      list.add(MtIface(
        name: n,
        type: x['type'],
        running: x['running'] == 'true',
        disabled: x['disabled'] == 'true',
        rxBps: rate('rx-byte'),
        txBps: rate('tx-byte'),
        defaultRoute: n == dr,
      ));
    }
    list.sort((x, y) {
      if (x.defaultRoute != y.defaultRoute) return x.defaultRoute ? -1 : 1;
      if (x.disabled != y.disabled) return x.disabled ? 1 : -1;
      return (y.rxBps ?? -1).compareTo(x.rxBps ?? -1);
    });
    var suggested = dr != null && validName(dr) ? dr : null;
    if (suggested == null) {
      for (final i in list) {
        if (!i.disabled && i.running && i.usable && i.type != 'bridge' && (i.rxBps ?? 0) > 0) {
          suggested = i.name;
          break;
        }
      }
    }
    return MtIfaceScan(ros: ros, ifaces: list, suggested: suggested);
  }

  static const _ifProp = '=.proplist=name,type,running,disabled,dynamic,rx-byte,tx-byte';

  /// ٢٥ ديسمبر (المالك: «تتاخر كلش من يحدده… ينقر اكثر من مره»): مركّز PPPoE يحمل آلاف منافذ جلسات المشتركين (dynamic) وآلاف مساراتها —
  /// طباعتها كلّها مرّتين كانت تؤخّر الورقة. بالـAPI يُطلب غير الديناميكيّ وحده (`?dynamic=true` ثمّ `?#!` = ما ليس كذلك، فيبقى ما لا
  /// يحمل الخاصّيّة) والمسار الافتراضيّ وحده؛ الويب لا يعرف الاستعلام فيعيد الكلّ ويُصفّى هنا كما كان.
  static const _ifQuery = ['?dynamic=true', '?#!'];
  static const _routeQuery = '?dst-address=0.0.0.0/0';

  /// منافذ السيرفر بقراءتين بينهما [sampleGap] + منفذ المسار الافتراضيّ + الإصدار. [onFirst]: القائمة بعد القراءة الأولى (أسماءٌ
  /// والمقترح، بلا معدّلات بعد) — فيختار الوكيل ويفعّل دون انتظار القراءة الثانية.
  static Future<MtIfaceScan> scan({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    void Function(MtIfaceScan first)? onFirst,
  }) async {
    final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    try {
      final res = await ch.query(['/system/resource/print', '=.proplist=version']);
      final ros = res.isEmpty ? '' : (res.first['version'] ?? '');
      final a = await ch.query(['/interface/print', _ifProp, ..._ifQuery]);
      final t0 = DateTime.now();
      var routes = const <Map<String, String>>[];
      try {
        routes = await ch.query(
            ['/ip/route/print', '=.proplist=dst-address,gateway,immediate-gw,gateway-status,active,disabled', _routeQuery]);
      } catch (_) {}
      if (onFirst != null) onFirst(build(a, a, 0, routes, ros));
      final left = sampleGap - DateTime.now().difference(t0);
      if (left > Duration.zero) await Future<void>.delayed(left);
      final b = await ch.query(['/interface/print', _ifProp, ..._ifQuery]);
      final dt = DateTime.now().difference(t0).inMilliseconds / 1000.0;
      return build(a, b, dt, routes, ros);
    } finally {
      await ch.close();
    }
  }

  /// عدّادا منفذٍ واحد الآن (لطريقة «من التطبيق») أو null إن غاب.
  static Future<({int rx, int tx})?> counters(
      {required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds, required String iface}) async {
    final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    try {
      // بالـAPI: هذا المنفذ وحده (لا آلاف منافذ المركّز كلّ دقيقة)؛ الويب يعيد الكلّ ويُصفّى بالاسم كما كان
      for (final x in await ch.query(['/interface/print', '=.proplist=name,rx-byte,tx-byte', '?name=$iface'])) {
        if (x['name'] == iface) {
          final rx = _int(x['rx-byte']);
          final tx = _int(x['tx-byte']);
          return rx == null || tx == null ? null : (rx: rx, tx: tx);
        }
      }
      return null;
    } finally {
      await ch.close();
    }
  }

  static List<String> _words(String cmd, Map<String, String> attrs) => [cmd, for (final e in attrs.entries) '=${e.key}=${e.value}'];

  /// سكربت الصفحة ومجدولها ⇒ يُحذفان (يُطبع كلّ شيءٍ ويُصفّى هنا: الويب لا يعرف استعلامات «?» الـAPI).
  @visibleForTesting
  static Future<int> removeOld(RouterOsChannel ch, MtTrafficPlan p) async {
    var n = 0;
    for (final (menu, name) in [('/system/scheduler', p.schedulerName), ('/system/script', p.scriptName)]) {
      if (!MtTrafficPlan.nameRe.hasMatch(name)) continue;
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

  static Future<bool> _has(RouterOsChannel ch, MtTrafficPlan p) async {
    final sc = (await ch.query(['/system/script/print', '=.proplist=name'])).any((x) => x['name'] == p.scriptName);
    final sh = (await ch.query(['/system/scheduler/print', '=.proplist=name'])).any((x) => x['name'] == p.schedulerName);
    return sc && sh;
  }

  static Future<void> _runNow(RouterOsChannel ch, MtTrafficPlan p) async {
    for (final x in await ch.query(['/system/script/print', '=.proplist=.id,name'])) {
      if (x['name'] == p.scriptName && x['.id'] != null) {
        await ch.query(['/system/script/run', '=.id=${x['.id']}']);
        return;
      }
    }
  }

  /// push: الخطّة على الراوتر ⇒ [MtTrafficInstallResult]. [onStep]: read · plan · add · wait.
  static Future<MtTrafficInstallResult> install({
    required int deviceId,
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    required String iface,
    void Function(String phase)? onStep,
  }) async {
    onStep?.call('read');
    final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
    final started = DateTime.now().millisecondsSinceEpoch;
    MtTrafficPlan? plan;
    var serverSet = false;
    try {
      final res = await ch.query(['/system/resource/print', '=.proplist=version']);
      final ros = res.isEmpty ? '' : (res.first['version'] ?? '');
      if (ros.isEmpty) throw MtInstallException(tl('تعذّر قراءة إصدار الراوتر'));
      onStep?.call('plan');
      final s = await requestSetup(deviceId: deviceId, iface: iface, method: 'push', ros: ros);
      final r = s.result;
      if (r == null || r.plan == null || r.token == null) throw MtInstallException(s.message ?? tl('تعذّر الآن — حاول بعد قليل'));
      serverSet = true;
      plan = r.plan;
      onStep?.call('add');
      await removeOld(ch, plan!);
      await ch.query(_words('/system/script/add', plan.script));
      await ch.query(_words('/system/scheduler/add', plan.scheduler));
      if (!await _has(ch, plan)) throw MtInstallException(tl('لم يُضَف السكربت على الراوتر — أعد المحاولة'));
      await _runNow(ch, plan);
      await confirmInstalled(token: r.token!, ros: ros);
      onStep?.call('wait');
      final reached = await _waitFirst(started);
      return MtTrafficInstallResult(reached: reached, ros: ros);
    } catch (e) {
      if (plan != null) {
        try {
          await removeOld(ch, plan);
        } catch (_) {}
      }
      // إعدادٌ عندنا بلا سكربتٍ على الراوتر لا يبقى («ننتظر أوّل قراءة» إلى الأبد) ⇒ يُلغى فتعود البطاقة لطلب السيرفر
      if (serverSet) {
        try {
          await turnOff();
        } catch (_) {}
      }
      throw MtInstallException(why(e));
    } finally {
      await ch.close();
    }
  }

  static Future<bool> _waitFirst(int sinceMs) async {
    final end = DateTime.now().add(firstWait);
    while (DateTime.now().isBefore(end)) {
      final st = await readStatus();
      final p = st?.config?.pushMs;
      if (p != null && p >= sinceMs - 5000) return true;
      await Future<void>.delayed(firstPoll);
    }
    return false;
  }

  /// الإزالة: عندنا أوّلاً (الرمز يُبطل فوراً)، ثمّ الحذف من الراوتر. تعذّر الراوتر ⇒ [routerError] يقول ما يُحذف يدويّاً، والإزالة عندنا تمّت.
  static Future<({bool ok, String? routerError})> uninstall(
      {required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds, bool touchRouter = true}) async {
    final r = await turnOff();
    final rm = r.remove;
    if (rm == null) throw MtInstallException(r.message ?? tl('تعذّر الآن — حاول بعد قليل'));
    if (!touchRouter) return (ok: true, routerError: null);
    try {
      final ch = await _open(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds);
      try {
        await removeOld(ch, rm);
      } finally {
        await ch.close();
      }
      return (ok: true, routerError: null);
    } catch (e) {
      return (ok: true, routerError: why(e));
    }
  }
}
