import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/agent_alerts_api.dart';
import '../models/network_device.dart';
import '../screens/network_devices/device_vitals.dart';

/// «القراءات الحسّاسة» (٤ نوفمبر — المرحلة ٢ من «تنبيهات الوكيل»، الخادم server/agentVitals.js): ما يقرؤه التطبيق من أجهزة الوكيل
/// (البطاقات، التسخين، اللوحة، وإعادة القراءة كلّ ١٠ د) يُرفع للخادم دفعةً كلّ دقيقة — المعالج والحرارة والفولتيّة والإشارة وCCQ — والخادم
/// يقرّر الإنذار (قراءتان، ومعدّل الجهاز نفسه للكهرباء والإشارة).
///   • لا يُرفع شيء ما لم تكن الميزة مفتوحةً لهذه الشركة ومفعّلةً عند الوكيل ([AgentAlertsApi.vitalsCached]).
///   • ردّ «active:false» (أُطفئت بالخادم) يوقفه ١٠ د؛ تعذّر الشبكة يُبقي الدفعة للمرّة القادمة.
///   • آخر قراءةٍ لكلّ جهاز وحدها (القراءة الأحدث تغلب) — لا تكدّس.
///   • «كل الشركات» (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل… ضيفوها وعمموها»): قراءة جهاز شركةٍ أخرى
///     ([companyOf]) تُرفع لخادمها موجَّهةً (companyRoutingAllow network-vitals-report) بحال ميزتها هناك ([companyVitals]) —
///     دفعةٌ لكلّ شركة، و«active:false» منها يوقفها وحدها. والمفتوحة كما كانت حرفاً.
class VitalsReporter {
  VitalsReporter._();
  static final VitalsReporter instance = VitalsReporter._();

  static const flushEvery = Duration(minutes: 1);
  static const pauseOnInactive = Duration(minutes: 10);
  static const maxBatch = 300;

  final Map<int, Map<String, dynamic>> _pending = {};
  Timer? _timer;
  DateTime? _pausedUntil;
  bool _sending = false;

  /// «كل الشركات»: شركة الجهاز إن لم تكن المفتوحة (مفتاحها)، وإلّا null — يضعه قسم الأجهزة حين يجمع الشركات، وnull خارج الوضع.
  String? Function(int id)? companyOf;

  /// حال «القراءات الحسّاسة» لكلّ شركةٍ أخرى (يقرؤه قسم الأجهزة موجَّهاً)، وما ينتظر الرفع لها، وتوقّفها بعد «active:false».
  final Map<String, AgentVitalsStatus> _vitalsBy = {};
  final Map<String, Map<int, Map<String, dynamic>>> _pendingBy = {};
  final Map<String, DateTime> _pausedBy = {};

  @visibleForTesting
  Map<String, Map<int, Map<String, dynamic>>> get pendingBy => _pendingBy;

  /// حال الميزة لشركةٍ أخرى بـ«كل الشركات» ([AgentAlertsApi.vitalsStatus] بمفتاحها).
  void companyVitals(String key, AgentVitalsStatus st) => _vitalsBy[key] = st;

  bool _wantedFor(String key) {
    final st = _vitalsBy[key];
    if (st == null || !st.available || !st.settings.enabled) return false;
    final p = _pausedBy[key];
    return p == null || now().isAfter(p);
  }

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// منفذ الاختبار: الرفع ([AgentAlertsApi.uploadVitals]؛ companyKey لشركةٍ أخرى بـ«كل الشركات»).
  @visibleForTesting
  static Future<bool?> Function(List<Map<String, dynamic>> readings, {String? companyKey}) upload = AgentAlertsApi.uploadVitals;

  @visibleForTesting
  Map<int, Map<String, dynamic>> get pending => _pending;

  /// قراءة جهازٍ بما يقيسه فعلاً (لا صفر لما لم يُقرأ) ⇒ null إن لم يحمل شيئاً من الخمسة.
  ///
  /// الإشارة لوصلةٍ لا لنقطة وصول (الفحص الأخير ٤ نوفمبر: سكترٌ يوبيكويتي بوضع AP أرسل «-96 dBm» — أرضيّة الضجيج، لا إشارة — فوصل
  /// المالكَ «📉 إشارة» كاذب): نقطة الوصول بمحطّةٍ واحدة (وصلة PtP) ⇒ إشارة تلك المحطّة؛ وبغير واحدة ⇒ `signal: null` صريحاً
  /// («لا تنطبق» — الخادم يغلق إنذاراً قديماً لها بصمت)؛ ومحطّاتها لم تُقرأ هذه المرّة ([DeviceGlance.peersKnown]) ⇒ لا مفتاح.
  ///
  /// وإشارة المحطّة **كيف تستقبلنا هي** (tx) لا ما نستقبله منها (٢٦ نوفمبر، المالك: «الإصلاح لازم بالتنبيهات هم» — القاعدة نفسها في
  /// البطاقة والبرج واللوحات والفحص الشامل، [PeerLink.agentSignal]) — بمفتاحها `sigtx` ومعه `signal: null`: للخادم صفٌّ ومعدّلٌ لها لا
  /// يرث معدّل الـrx (فرقُ الهوائيَّين كان سيُقرأ «📉 إشارة» كاذبة لحظة التحديث). محطّةٌ لا ترسل إشارتها ⇒ rx في `signal` كما كان
  /// (والخادم لا يحكم به ما دام tx وصل خلال يوم)؛ وبغير محطّةٍ واحدة ⇒ null صريح للاثنين.
  @visibleForTesting
  static Map<String, dynamic>? readingOf(int id, DeviceGlance g, {List<PeerLink> peers = const []}) {
    final m = <String, dynamic>{'id': id};
    if (g.cpu != null) m['cpu'] = g.cpu;
    if (g.temp != null) {
      m['temp'] = g.temp;
      // حسّاس المعالج (Mimosa C5): الخادم يحكم بحدّه (+20°) — والخادم القديم يتجاهل المفتاح
      if (g.tempIsCpu) m['temp_cpu'] = 1;
    }
    final v = g.voltage;
    if (v != null && v > 0) m['volt'] = double.parse(v.toStringAsFixed(1));
    if (g.isAp != true) {
      final s = g.signal;
      if (s != null && s < 0) m['signal'] = s;
    } else if (g.peersKnown) {
      final one = peers.length == 1 ? peers.single : null;
      final tx = one?.txSignal;
      if (tx != null && tx < 0) {
        m['sigtx'] = tx;
        m['signal'] = null;
      } else {
        final s = one?.signal;
        m['signal'] = s != null && s < 0 ? s : null;
        if (one == null) m['sigtx'] = null;
      }
    }
    final c = g.ccq;
    if (c != null && c > 0) m['ccq'] = c;
    return m.length > 1 ? m : null;
  }

  bool get _wanted {
    final st = AgentAlertsApi.vitalsCached;
    if (st == null || !st.available || !st.settings.enabled) return false;
    final p = _pausedUntil;
    return p == null || now().isAfter(p);
  }

  /// يُستدعى بعد كلّ قراءةٍ ناجحة ([DeviceVitals.fetch]).
  void record(NetworkDevice d, DeviceGlance g, {List<PeerLink> peers = const []}) {
    final key = companyOf?.call(d.id);
    if (key != null) {
      // جهاز شركةٍ أخرى بـ«كل الشركات» ⇒ لخادمها، بحال ميزتها هناك
      if (!_wantedFor(key)) return;
      final r = readingOf(d.id, g, peers: peers);
      if (r == null) return;
      (_pendingBy[key] ??= {})[d.id] = r;
      _timer ??= Timer(flushEvery, flush);
      return;
    }
    if (!_wanted) return;
    final r = readingOf(d.id, g, peers: peers);
    if (r == null) return;
    _pending[d.id] = r;
    _timer ??= Timer(flushEvery, flush);
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_sending) return;
    if (_pendingBy.isNotEmpty) await _flushOthers();
    if (_pending.isEmpty) {
      if (_pendingBy.isNotEmpty) _timer ??= Timer(flushEvery, flush);
      return;
    }
    if (!_wanted) {
      _pending.clear();
      return;
    }
    _sending = true;
    final batch = _pending.values.take(maxBatch).toList();
    for (final r in batch) {
      _pending.remove(r['id']);
    }
    try {
      final active = await upload(batch);
      if (active == false) {
        _pausedUntil = now().add(pauseOnInactive);
        _pending.clear();
      } else if (active == null) {
        // تعذّر الإرسال: تعود الدفعة — والأحدث منها (إن قُرئ أثناء الإرسال) يغلب
        for (final r in batch) {
          _pending.putIfAbsent(r['id'] as int, () => r);
        }
      }
    } finally {
      _sending = false;
      if (_pending.isNotEmpty || _pendingBy.isNotEmpty) _timer ??= Timer(flushEvery, flush);
    }
  }

  /// «كل الشركات»: دفعة كلّ شركةٍ أخرى لخادمها (موجَّهة) — القواعد نفسها: «active:false» يوقفها وحدها [pauseOnInactive]، وتعذّر
  /// الإرسال يُعيد دفعتها للمرّة القادمة (والأحدث يغلب).
  Future<void> _flushOthers() async {
    _sending = true;
    try {
      for (final key in _pendingBy.keys.toList()) {
        final m = _pendingBy[key];
        if (m == null || m.isEmpty) {
          _pendingBy.remove(key);
          continue;
        }
        if (!_wantedFor(key)) {
          _pendingBy.remove(key);
          continue;
        }
        final batch = m.values.take(maxBatch).toList();
        for (final r in batch) {
          m.remove(r['id']);
        }
        final active = await upload(batch, companyKey: key);
        if (active == false) {
          _pausedBy[key] = now().add(pauseOnInactive);
          _pendingBy.remove(key);
        } else if (active == null) {
          final back = _pendingBy[key] ??= {};
          for (final r in batch) {
            back.putIfAbsent(r['id'] as int, () => r);
          }
        }
        if ((_pendingBy[key]?.isEmpty ?? false)) _pendingBy.remove(key);
      }
    } finally {
      _sending = false;
    }
  }

  /// تبديل الشركة/الخروج — لا تُرفع قراءات شركةٍ لأخرى.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _pausedUntil = null;
    _pendingBy.clear();
    _pausedBy.clear();
    _vitalsBy.clear();
    companyOf = null;
  }
}
