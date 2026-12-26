import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/main_traffic_api.dart';
import '../../api/network_devices_api.dart';
import '../../services/active_company.dart';
import '../../services/main_traffic_installer.dart';
import '../../services/main_traffic_live.dart';

/// حال «حركة المرور» للجلسة: الحال من الخادم (يُعاد كلّ دقيقة والبطاقة ظاهرة)، وإخفاء البطاقة محلّيّاً لكلّ صفحة، وقراءة «من التطبيق».
class MainTrafficStore {
  MainTrafficStore._();

  static final status = ValueNotifier<MainTrafficStatus?>(null);

  /// أُخفيت البطاقة على هذا الجهاز وحده — ظهورها الفعليّ وإرجاعها من [MainTrafficVisibility].
  static final hidden = ValueNotifier<bool>(false);

  @visibleForTesting
  static Future<MainTrafficStatus?> Function() fetch = MainTrafficApi.status;
  @visibleForTesting
  static Future<int?> Function(List<Map<String, int>>) postSamples = MainTrafficApi.samples;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(int id) credsOf = (id) => NetworkDevicesApi.getCredentials(id);
  @visibleForTesting
  static Future<({int rx, int tx})?> Function(
      {required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds, required String iface}) readCounters =
      MainTrafficInstaller.counters;
  @visibleForTesting
  static int Function() nowMs = () => DateTime.now().millisecondsSinceEpoch;

  /// الصفحة المفتوحة الآن — مفتاح ما يُحفظ لها على الجهاز.
  static String pageKey() {
    final c = ActiveCompany.current;
    return '${c?.sasCode ?? ''}|${c?.username ?? ''}';
  }

  static String get _hideKey => 'main_traffic.hidden.${pageKey()}';

  /// تعذّر ⇒ تبقى آخر حالٍ معروفة (لا تختفي البطاقة لعثرة شبكة)؛ غير مفتوح ⇒ [MainTrafficStatus.off].
  static Future<MainTrafficStatus?> load() async {
    final s = await fetch();
    if (s != null) status.value = s;
    return status.value;
  }

  static Future<void> loadHidden() async {
    try {
      final p = await SharedPreferences.getInstance();
      hidden.value = p.getBool(_hideKey) ?? false;
    } catch (_) {
      hidden.value = false;
    }
  }

  static Future<void> setHidden(bool v) async {
    hidden.value = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_hideKey, v);
    } catch (_) {}
  }

  /// تبدّلت الشركة أو انتهت الجلسة: لا حال شركةٍ تحت اسم أخرى.
  static void reset() {
    status.value = null;
    hidden.value = false;
    _prev = null;
    MainTrafficLive.reset();
  }

  static ({int rx, int tx, int at, int deviceId, String iface})? _prev;

  /// «من التطبيق»: قراءة عدّادَي المنفذ الآن، والمعدّل من القراءة السابقة (٢٠ث–١٠د)، ثمّ إرساله. null ⇒ لا عيّنة هذه المرّة.
  static Future<Map<String, int>?> sampleOnce(MainTrafficStatus s) async {
    final cfg = s.config;
    if (cfg == null || cfg.push || cfg.deviceMissing) return null;
    MtServerCandidate? dev;
    for (final c in s.candidates) {
      if (c.id == cfg.deviceId) dev = c;
    }
    if (dev == null || !dev.hasCreds || dev.ip.isEmpty) return null;
    try {
      final creds = await credsOf(dev.id);
      final c = await readCounters(ip: dev.ip, protocol: dev.protocol, apiPort: dev.apiPort, creds: creds, iface: cfg.iface);
      final t = nowMs();
      if (c == null) {
        _prev = null;
        return null;
      }
      final p = _prev;
      _prev = (rx: c.rx, tx: c.tx, at: t, deviceId: cfg.deviceId, iface: cfg.iface);
      if (p == null || p.deviceId != cfg.deviceId || p.iface != cfg.iface) return null;
      final dt = (t - p.at) / 1000;
      if (dt < 20 || dt > 600 || c.rx < p.rx || c.tx < p.tx) return null;
      final sample = {'at_ms': t, 'rx_bps': ((c.rx - p.rx) * 8 / dt).round(), 'tx_bps': ((c.tx - p.tx) * 8 / dt).round()};
      await postSamples([sample]);
      return sample;
    } catch (_) {
      return null;
    }
  }
}
