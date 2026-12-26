import 'package:flutter/foundation.dart';

import '../models/network_device.dart';
import '../models/radio_edit.dart';
import 'mikrotik_radio_edit.dart';
import 'network_devices_api.dart';
import 'ubnt_air_scan.dart' show UbntAirScan;
import 'ubnt_radio_edit.dart';

export 'mikrotik_radio_edit.dart' show RadioLinkLost;

/// جلسة «تعديل إعدادات الراديو» على جهازٍ واحد — وجهٌ واحد للشاشة أيّاً كان النوع ([MikrotikRadioEdit] · [UbntRadioEdit]).
abstract class RadioEditSession {
  RadioEditKind get kind;

  /// المهلة قبل أن يرجع الجهاز وحده لخطّةٍ بعينها (يوبيكويتي: يحسبها الجهاز بقاعدته؛ ميكروتك: ما نطلبه).
  Duration undoAfter(RadioEditState now, RadioPlan plan);

  Future<RadioEditState> read({bool full = true});

  /// يسلّح التراجع ثمّ يطبّق. يرمي [RadioEditException] حين لم يُغيَّر شيء، و[RadioLinkLost] حين انقطع الاتّصال بعد التسليح.
  /// [undoAfter]: مهلةٌ غير مهلة [RadioEditSession.undoAfter] (الوصلة بطرفيها تطلب مهلةً أطول) — يُهملها مَن يحسب الجهازُ مهلته (يوبيكويتي).
  Future<RadioPending> apply(RadioPlan plan, RadioEditState now, {Duration? undoAfter});
  Future<void> confirm(RadioPending p);
  Future<void> revert(RadioPending p);

  /// بعد «ثبّت»: هل حُفظ؟ true/false، أو null = لم يُعرف بعد.
  Future<bool?> saved();

  /// اتّصالٌ جديد بعد انقطاع. false = لم يصل بعد.
  Future<bool> reconnect();
  Future<void> close();
}

/// يفتح الجلسة المناسبة للجهاز. يُستبدل في الاختبار.
class RadioEditSessions {
  RadioEditSessions._();

  /// هل يُعدَّل راديو هذا الجهاز من هنا؟ ميكروتك (عبر الـAPI، أو SSH لمن أقفله) ويوبيكويتي airOS 6 — و[firmware] حين عُرف يستثني ما لم
  /// تُقرأ صفحته (airOS 5 · 8 · UISP).
  static bool supports(NetworkDevice d, {String? firmware}) {
    if (d.protocol == 'snmp' || d.protocol == 'telnet') return false;
    return switch (d.brand.toLowerCase()) {
      'mikrotik' => true,
      'ubnt' => (firmware ?? '').trim().isEmpty || UbntAirScan.supportedFirmware(firmware),
      _ => false,
    };
  }

  @visibleForTesting
  static Future<RadioEditSession> Function(NetworkDevice d, String? iface) opener = _open;

  @visibleForTesting
  static void resetForTest() => opener = _open;

  static Future<RadioEditSession> open(NetworkDevice d, {String? iface}) => opener(d, iface);

  static Future<RadioEditSession> _open(NetworkDevice d, String? iface) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    if (d.brand.toLowerCase() == 'ubnt') {
      return _AirSession(d, creds, await UbntRadioEdit.open(ip: d.ip, port: d.protocol == 'ssh' ? (d.apiPort ?? 22) : 22, creds: creds));
    }
    return _RosSession(d, creds, iface, await MikrotikRadioEdit.open(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds, iface: iface));
  }
}

class _RosSession implements RadioEditSession {
  _RosSession(this._d, this._creds, this._iface, this._s);
  final NetworkDevice _d;
  final Map<String, dynamic> _creds;
  String? _iface;
  MikrotikRadioEdit _s;

  @override
  RadioEditKind get kind => RadioEditKind.routerOs;

  /// نقطة وصولٍ تُدار من جهة السلك: دقيقةٌ ونصف تكفي لعودة المتّصلين؛ محطّةٌ قد نصلها عبر وصلتها نفسها: ثلاث دقائق.
  @override
  Duration undoAfter(RadioEditState now, RadioPlan plan) => now.isAp ? MikrotikRadioEdit.undoAfterDefault : const Duration(minutes: 3);

  @override
  Future<RadioEditState> read({bool full = true}) async {
    final st = await _s.read(full: full);
    _iface = st.iface;
    return st;
  }

  @override
  Future<RadioPending> apply(RadioPlan plan, RadioEditState now, {Duration? undoAfter}) => _s.apply(plan, undoAfter: undoAfter ?? this.undoAfter(now, plan));
  @override
  Future<void> confirm(RadioPending p) => _s.confirm(p);
  @override
  Future<void> revert(RadioPending p) => _s.revert(p);
  @override
  Future<bool?> saved() async => true; // إعداد RouterOS محفوظٌ لحظة كتابته
  @override
  Future<bool> reconnect() async {
    await _s.close();
    try {
      _s = await MikrotikRadioEdit.open(ip: _d.ip, protocol: _d.protocol, apiPort: _d.apiPort, creds: _creds, iface: _iface);
      return true;
    } on RadioEditException {
      return false;
    }
  }

  @override
  Future<void> close() => _s.close();
}

class _AirSession implements RadioEditSession {
  _AirSession(this._d, this._creds, this._s);
  final NetworkDevice _d;
  final Map<String, dynamic> _creds;
  final UbntRadioEdit _s;

  @override
  RadioEditKind get kind => RadioEditKind.airOs;
  @override
  Duration undoAfter(RadioEditState now, RadioPlan plan) => Duration(seconds: RadioEditPlanner.airTestSeconds({...now.raw, ...plan.set}));
  @override
  Future<RadioEditState> read({bool full = true}) => _s.read(full: full);
  @override
  Future<RadioPending> apply(RadioPlan plan, RadioEditState now, {Duration? undoAfter}) => _s.apply(plan, now: now);
  @override
  Future<void> confirm(RadioPending p) => _s.confirm(p);
  @override
  Future<void> revert(RadioPending p) => _s.revert(p);
  @override
  Future<bool?> saved() => _s.saved();
  @override
  Future<bool> reconnect() => _s.reconnect();
  @override
  Future<void> close() async => _s.close();

  // ignore: unused_element
  (NetworkDevice, Map<String, dynamic>) get _kept => (_d, _creds);
}
