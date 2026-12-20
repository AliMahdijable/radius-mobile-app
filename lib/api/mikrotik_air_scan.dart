import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/air_scan.dart';
import '../models/radio_band.dart';
import 'mikrotik_api.dart';
import 'mikrotik_binary_api.dart';

/// حال راديو قبل فحص الجوّ — ما تعرضه نافذة التأكيد بأرقامٍ طازجة.
@immutable
class AirRadioState {
  const AirRadioState({
    required this.name,
    required this.isAp,
    this.band,
    this.clients,
    this.scanList = '',
    this.protocol = '',
    this.running = true,
  });

  final String name;
  final bool isAp;

  /// قناته الآن (من monitor ثمّ الإعداد) — null حين لا تُعرف.
  final RadioBand? band;

  /// المتّصلون عليه الآن (وعلى واجهاته الافتراضيّة) — null حين لم يقل الجهاز عدداً.
  final int? clients;

  /// قائمة المسح كما كتبها الجهاز: الفحص يغطّيها وحدها.
  final String scanList;

  /// البروتوكول العامل («802.11» · «nv2» · «nstreme»).
  final String protocol;
  final bool running;

  /// الفحص الخلفيّ (بلا ترك القناة) يعمل ببروتوكول 802.11 وحده.
  bool get backgroundOk => protocol.toLowerCase() == '802.11';

  /// حدّا قائمة المسح حين كُتبت مدىً واحداً («5200-5400»)، وإلّا null («default»، قائمة تردّدات، اسم قناة).
  ({int low, int high})? get scanRange {
    final m = RegExp(r'^\s*(\d{4,5})\s*-\s*(\d{4,5})\s*$').firstMatch(scanList);
    if (m == null) return null;
    final a = int.parse(m.group(1)!);
    final b = int.parse(m.group(2)!);
    return a < b ? (low: a, high: b) : null;
  }

  /// كم ثانيةً يُقاس الانشغال: أربع مرّاتٍ على القائمة (الجهاز يقيس ~22 تردّداً بالثانية — قيس حيّاً)، بين 12 و26 ثانية.
  /// القراءة الواحدة لحظيّة تتأرجح (في 12 ثانية على 41 تردّداً نال بعضها 3 قراءات وبعضها 11) ⇒ مدّةٌ أقصر أرقامها أضعف.
  /// قائمةٌ لا يُعرف طولها («default» = كلّ ما يسمح به الجهاز) ⇒ 22.
  Duration get monitorFor {
    final r = scanRange;
    if (r == null) return const Duration(seconds: 22);
    final freqs = (r.high - r.low) ~/ 5 + 1;
    final pass = (freqs / 22).ceil();
    return Duration(seconds: (pass * 4 + 4).clamp(12, 26));
  }
}

/// «فحص الجوّ» على ميكروتك (RouterOS 6، حزمة wireless) عبر الـAPI الثنائيّ — الصيغ كما التُقطت حيّةً ٢٠ ديسمبر
/// ([AirScan]). ثلاثة أوامر وحدها، كلّها مؤقّتة بمدّةٍ تُنهيها (`=duration=`) ولا تغيّر إعداداً:
/// - `/interface/wireless/frequency-monitor` — انشغال كلّ تردّدٍ من قائمة المسح (يترك الراديو قناته مدّة القياس).
/// - `/interface/wireless/scan` — الشبكات المرئيّة (يترك قناته كذلك).
/// - `/interface/wireless/scan =background=yes` — الشبكات وحدها بلا ترك القناة (802.11 وحده؛ يرى أقلّ).
///
/// ⛔ لا `set` ولا أيّ كتابة: قائمة مسح الجهاز تُقرأ كما هي — وما خارجها لا يُفحص (تغييرها كتابةٌ ليست من هذه المرحلة).
/// ⛔ الـAPI وحده: صيغة هذه الأوامر عبر الويب (REST) وSSH لم تُلتقط — لا يُدّعى ما لم يُرَ.
class MikrotikAirScan {
  MikrotikAirScan._();

  static const _printProps = 'name,mode,disabled,running,frequency,channel-width,band,scan-list,master-interface,wireless-protocol';
  static const _monitorProps = 'status,channel,registered-clients,wireless-protocol';

  /// مدّة فحص الشبكات (العاديّ والخلفيّ).
  static const scanFor = Duration(seconds: 8);

  /// هامش فوق مدّة الأمر قبل اعتبار الجهاز صامتاً.
  static const _margin = Duration(seconds: 8);

  /// عميل الـAPI — يُستبدل في الاختبار.
  @visibleForTesting
  static MikrotikBinaryClient Function(String ip, int port, String user, String pass, Duration timeout) clientFactory = _client;

  static MikrotikBinaryClient _client(String ip, int port, String user, String pass, Duration timeout) =>
      MikrotikBinaryClient(host: ip, port: port, user: user, pass: pass, timeout: timeout);

  /// منفذ الـAPI الثنائيّ للجهاز: المسجَّل إن كان له، وإلّا 8728 (جهازٌ مسجَّلٌ بالويب أو SSH قد يكون الـAPI مفتوحاً عليه).
  static int apiPortOf({String? protocol, int? apiPort}) {
    if (protocol == 'ssh' || apiPort == null || const {22, 80, 443}.contains(apiPort)) return 8728;
    return apiPort;
  }

  static ({String user, String pass}) _creds(String? protocol, Map<String, dynamic> creds) {
    if (protocol == 'snmp') throw MikrotikException('فحص الجوّ يحتاج الـAPI — SNMP للقراءة فقط');
    final user = (creds['user'] ?? '').toString();
    if (user.isEmpty) throw MikrotikException('لم يتم إعداد بيانات الدخول للجهاز');
    return (user: user, pass: (creds['pass'] ?? '').toString());
  }

  static Future<T> _session<T>(
    String ip,
    int port,
    ({String user, String pass}) c,
    Duration timeout,
    Future<T> Function(MikrotikBinaryClient api) body,
  ) async {
    final api = clientFactory(ip, port, c.user, c.pass, timeout);
    try {
      try {
        await api.connect();
      } catch (e) {
        final refused = e.toString().contains('refused');
        throw MikrotikException(refused
            ? 'فحص الجوّ يحتاج منفذ الـAPI ($port) مفتوحاً على الجهاز (IP ← Services ← api)'
            : 'تعذّر الوصول لمنفذ الـAPI ($port) — تأكّد أنّك على شبكة الجهاز');
      }
      await api.login();
      return await body(api);
    } finally {
      try {
        await api.close();
      } catch (_) {}
    }
  }

  static bool _true(String? v) => (v ?? '').toLowerCase() == 'true';

  /// راديوات الجهاز المفعّلة بحالها الآن (الافتراضيّة تُحسب على أمّها) — قراءةٌ فقط: `print` ثمّ `monitor` لكلّ واجهة.
  static Future<List<AirRadioState>> radios({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 6),
  }) {
    final c = _creds(protocol, creds);
    return _session(ip, apiPortOf(protocol: protocol, apiPort: apiPort), c, timeout, (api) async {
      final List<Map<String, String>> rows;
      try {
        rows = await api.query(['/interface/wireless/print', '=.proplist=$_printProps']);
      } on MikrotikBinaryException catch (e) {
        if (e.message.contains('no such command')) {
          throw MikrotikException('فحص الجوّ يعمل على واجهات wireless (RouterOS 6) — هذا الجهاز بلاها');
        }
        rethrow;
      }
      final live = [for (final w in rows) if ((w['name'] ?? '').isNotEmpty && !_true(w['disabled'])) w];
      final mon = <String, Map<String, String>>{};
      for (final w in live) {
        try {
          final r = await api.query(['/interface/wireless/monitor', '=numbers=${w['name']}', '=once=', '=.proplist=$_monitorProps']);
          if (r.isNotEmpty) mon[w['name']!] = r.first;
        } on MikrotikBinaryException {/* واجهةٌ لا تُراقَب: حالها مجهول */}
      }
      final out = <AirRadioState>[];
      for (final w in live) {
        final name = w['name']!;
        if ((w['master-interface'] ?? '').isNotEmpty) continue;
        final m = mon[name] ?? const <String, String>{};
        final isAp = MikrotikWireless.apMode(w['mode'] ?? '');
        // المتّصلون على الراديو = على واجهته وواجهاته الافتراضيّة؛ واحدةٌ بلا رقم ⇒ مجهول
        int? clients = 0;
        for (final v in live) {
          if (v['name'] != name && v['master-interface'] != name) continue;
          if (!MikrotikWireless.apMode(v['mode'] ?? '')) continue;
          final k = MikrotikWireless.countOrNull(mon[v['name']]?['registered-clients']);
          if (k == null || clients == null) {
            clients = null;
          } else {
            clients += k;
          }
        }
        final wl = MikrotikWireless.fromApiMap({...w, if ((m['channel'] ?? '').isNotEmpty) 'monitor-channel': m['channel']!});
        out.add(AirRadioState(
          name: name,
          isAp: isAp,
          band: wl.radioBand,
          clients: isAp ? clients : null,
          scanList: (w['scan-list'] ?? '').trim(),
          protocol: (m['wireless-protocol'] ?? '').trim(),
          running: (m['status'] ?? '').isNotEmpty ? !(m['status']!.contains('disabled')) : _true(w['running']),
        ));
      }
      return out;
    });
  }

  /// يفحص الجوّ حول [radio]. [background]: الشبكات وحدها بلا ترك القناة؛ وإلّا انشغال التردّدات ثمّ الشبكات (الراديو يترك
  /// قناته مدّة الأمرين — المتّصلون عليه ينقطعون ثمّ يعودون). [onStep] للتقدّم: اسم الخطوة ومدّتها.
  static Future<AirScan> run({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    required AirRadioState radio,
    required bool background,
    void Function(AirScanStep step, Duration lasts)? onStep,
  }) async {
    if (!RegExp(r'^[A-Za-z0-9_.\-]{1,40}$').hasMatch(radio.name)) {
      // اسم الواجهة يدخل كلمة الأمر كما هو — اسمٌ بغير هذه الحروف لا يُرسل
      throw MikrotikException('اسم الواجهة «${radio.name}» فيه حروفٌ لا يقبلها الفحص — سمّها بحروفٍ لاتينيّة وأرقام');
    }
    if (background && !radio.backgroundOk) {
      throw MikrotikException('الفحص بلا قطع يعمل ببروتوكول 802.11 وحده');
    }
    final c = _creds(protocol, creds);
    final monitorFor = radio.monitorFor;
    final longest = background ? scanFor : (monitorFor > scanFor ? monitorFor : scanFor);
    final started = DateTime.now();
    return _session(ip, apiPortOf(protocol: protocol, apiPort: apiPort), c, longest + _margin, (api) async {
      var usage = const <AirUse>[];
      List<AirNetwork> networks;
      if (background) {
        onStep?.call(AirScanStep.networks, scanFor);
        networks = AirScan.networksFromRows(await api.query(
            ['/interface/wireless/scan', '=number=${radio.name}', '=duration=${scanFor.inSeconds}', '=background=yes']));
      } else {
        onStep?.call(AirScanStep.usage, monitorFor);
        usage = AirScan.usageFromRows(await api.query(
            ['/interface/wireless/frequency-monitor', '=number=${radio.name}', '=duration=${monitorFor.inSeconds}']));
        onStep?.call(AirScanStep.networks, scanFor);
        networks = AirScan.networksFromRows(
            await api.query(['/interface/wireless/scan', '=number=${radio.name}', '=duration=${scanFor.inSeconds}']));
      }
      // هل عاد لقناته شغّالاً؟ (قراءةٌ واحدة — تعذّرها لا يُسقط الفحص: يبقى «لم يُتحقّق»)
      onStep?.call(AirScanStep.verify, const Duration(seconds: 1));
      bool? back;
      try {
        final r = await api.query(['/interface/wireless/monitor', '=numbers=${radio.name}', '=once=', '=.proplist=$_monitorProps']);
        if (r.isNotEmpty) {
          final now = RadioBand.fromMikrotikChannel(r.first['channel']);
          final status = (r.first['status'] ?? '').toLowerCase();
          final up = status.startsWith('running') || status.startsWith('connected');
          back = radio.band == null || now == null ? (status.isEmpty ? null : up) : (up && now == radio.band);
        }
      } on MikrotikBinaryException {/* مجهول */}
      return AirScan(
        at: DateTime.now(),
        iface: radio.name,
        own: radio.band,
        background: background,
        networks: networks,
        usage: usage,
        scanList: radio.scanList,
        took: DateTime.now().difference(started),
        backOnChannel: back,
        clientsBefore: radio.clients,
      );
    });
  }
}

/// خطوات الفحص للتقدّم.
enum AirScanStep { usage, networks, verify }
