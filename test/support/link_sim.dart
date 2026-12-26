import 'package:rad_mysvcs/api/radio_edit_session.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

/// محاكي وصلةٍ لاسلكيّة بطرفيها (ميكروتك أو يوبيكويتي) لاختبار «الوصلة بطرفيها»: طرفان بإعدادٍ يتغيّر، تراجعٌ مسلَّح على كلٍّ
/// منهما يعمل عند موعده، ووصلةٌ تقوم حين يتطابق الطرفان (اسم الشبكة والعرض وتردّدٌ في قائمة مسح المحطّة) بعد زمن ارتباط — وطرفٌ
/// يُوصَل **عبر الوصلة** يُفقد ما دامت مقطوعة. القواعد هنا مكتوبةٌ باستقلالٍ عن كود التطبيق.
class LinkWorld {
  LinkWorld({DateTime? start}) : now = start ?? DateTime(2026, 12, 26, 5, 0);

  DateTime now;
  late SimEnd ap, sta;

  /// كم ثانيةً تحتاج المحطّة لتعود بعد أن يتطابق الطرفان.
  int assocSeconds = 12;

  /// وصلةٌ لا تقوم بإعدادٍ بعينه (تشويشٌ على التردّد الجديد مثلاً) ولو تطابق الطرفان.
  bool Function(Map<String, String> ap, Map<String, String> sta)? blocked;

  /// متى تقوم الوصلة (لحظة تطابق الطرفين + زمن الارتباط **وقتها**)؛ null = الطرفان غير متطابقين.
  DateTime? _upAt;
  final log = <String>[];

  static bool _covers(String list, String freq) {
    final v = list.trim().toLowerCase();
    if (v.isEmpty || v == 'default') return true;
    final f = int.tryParse(freq) ?? 0;
    for (final t in v.split(',')) {
      // اسم قائمة قنواتٍ معرَّفة على الراوتر: هو يعرف ما فيها — تُعدّ هنا شاملة
      if (!RegExp(r'^[\d\s-]+$').hasMatch(t)) return true;
      final p = t.split('-').map((x) => int.tryParse(x.trim()) ?? -1).toList();
      if (p.length == 1 && p[0] == f) return true;
      if (p.length == 2 && f >= p[0] && f <= p[1]) return true;
    }
    return false;
  }

  bool get matches {
    final a = ap.cfg, s = sta.cfg;
    if (a[ap.ssidKey] != s[sta.ssidKey]) return false;
    if (a[ap.widthKey] != s[sta.widthKey]) return false;
    if (!_covers(s[sta.scanKey] ?? '', a[ap.freqKey] ?? '')) return false;
    return !(blocked?.call(a, s) ?? false);
  }

  bool get linkUp => matches && _upAt != null && !now.isBefore(_upAt!);

  /// يُنادى بعد كلّ تغييرٍ في إعداد طرف.
  void recompute() {
    if (!matches) {
      _upAt = null;
    } else {
      _upAt ??= now.add(Duration(seconds: assocSeconds));
    }
  }

  /// يمضي الوقت: تراجعٌ بلغ موعده يعمل.
  void tick(Duration d) {
    now = now.add(d);
    for (final e in [ap, sta]) {
      final a = e.armed;
      if (a != null && !now.isBefore(a.deadline)) {
        e.cfg.addAll(a.undo);
        e.armed = null;
        log.add('${e.name} auto-revert');
        recompute();
      }
    }
  }
}

class SimEnd implements RadioEditSession {
  SimEnd(this.w, this.name, {required this.isAp, required this.viaLink, required this.cfg, this.kind = RadioEditKind.routerOs});

  final LinkWorld w;
  final String name;
  final bool isAp;

  /// نصله عبر الوصلة نفسها (يُفقد ما دامت مقطوعة).
  bool viaLink;
  Map<String, String> cfg;
  @override
  final RadioEditKind kind;

  ({Map<String, String> undo, DateTime deadline, String token})? armed;
  bool connected = true;
  int _tokens = 0;

  // أعطالٌ تُحقن
  Object? applyFails;
  bool down = false;
  bool confirmReplyLost = false;
  bool confirmExpires = false;
  Object? revertFails;

  /// يُنادى أوّل «ثبّت» (يحقن الاختبار به عطلاً في لحظته).
  void Function()? onConfirm;

  /// قراءةٌ تنتظر (جهازٌ بطيء الردّ).
  Future<void>? readGate;
  final log = <String>[];
  final windows = <Duration?>[];

  bool get _ros => kind == RadioEditKind.routerOs;
  String get ssidKey => _ros ? 'ssid' : RadioEditPlanner.airSsid;
  String get widthKey => _ros ? 'channel-width' : RadioEditPlanner.airChanbw;
  String get freqKey => _ros ? 'frequency' : RadioEditPlanner.airFreq;
  String get scanKey => _ros ? 'scan-list' : RadioEditPlanner.airScanChannels;

  bool get reachable => !down && (!viaLink || w.linkUp);

  int get _width {
    final v = cfg[widthKey] ?? '';
    if (!_ros) return int.tryParse(v) ?? 20;
    if (v.startsWith('20/40/80')) return 80;
    if (v.startsWith('20/40')) return 40;
    return int.tryParse(v.replaceAll('mhz', '')) ?? 20;
  }

  RadioEditState get state {
    final a = armed;
    return RadioEditState(
      kind: kind,
      iface: _ros ? 'wlan1' : 'ath0',
      isAp: isAp,
      raw: Map.unmodifiable(Map.of(cfg)),
      freqMhz: int.tryParse(cfg[freqKey] ?? ''),
      widthMhz: _width,
      blocksBelow: 0,
      ssid: cfg[ssidKey] ?? '',
      scanList: _ros ? (cfg[scanKey] ?? '') : ((cfg[RadioEditPlanner.airScanStatus] ?? 'disabled') == 'enabled' ? (cfg[scanKey] ?? '') : ''),
      clients: isAp ? (w.linkUp ? 1 : 0) : null,
      pending: a == null ? null : RadioPending(token: a.token, deadline: a.deadline, undo: a.undo),
    );
  }

  void _need(String what) {
    if (!connected || !reachable) {
      connected = false;
      throw RadioEditException('تعذّر الوصول إلى $name ($what)', code: 'net');
    }
  }

  @override
  Duration undoAfter(RadioEditState now, RadioPlan plan) => _ros ? (isAp ? const Duration(seconds: 90) : const Duration(minutes: 3)) : const Duration(seconds: 180);

  @override
  Future<RadioEditState> read({bool full = true}) async {
    final g = readGate;
    if (g != null) await g;
    _need('read');
    return state;
  }

  @override
  Future<RadioPending> apply(RadioPlan plan, RadioEditState now, {Duration? undoAfter}) async {
    log.add('apply');
    w.log.add('$name apply');
    windows.add(undoAfter);
    _need('apply');
    if (applyFails != null) throw applyFails!;
    if (armed != null) throw RadioEditException('على الجهاز تغييرٌ سابق لم يُثبَّت', code: 'refused');
    // خطّة طرفٍ وصلت الطرف الآخر: المحطّة لا يُكتب تردّدها (تتبع نقطة وصولها)، وخطّةٌ من نوعٍ غير نوع الجهاز لا تُكتب
    if (plan.kind != kind) throw StateError('خطّة $kind وصلت جهازاً من نوعٍ آخر');
    if (!isAp && plan.set.containsKey(freqKey)) throw StateError('خطّة جهاز البثّ وصلت المحطّة');
    // يوبيكويتي يحسب مهلته بنفسه — يُهمل ما طُلب
    final window = _ros ? (undoAfter ?? this.undoAfter(now, plan)) : this.undoAfter(now, plan);
    final a = (undo: Map<String, String>.of(plan.undo), deadline: w.now.add(window), token: '$name-${++_tokens}');
    armed = a;
    cfg.addAll(plan.set);
    w.recompute();
    final p = RadioPending(token: a.token, deadline: a.deadline, undo: a.undo);
    if (!reachable) {
      connected = false;
      throw RadioLinkLost(p);
    }
    return p;
  }

  @override
  Future<void> confirm(RadioPending p) async {
    log.add('confirm');
    w.log.add('$name confirm');
    final hook = onConfirm;
    onConfirm = null;
    hook?.call();
    _need('confirm');
    if (confirmExpires) {
      confirmExpires = false;
      final a = armed;
      if (a != null) {
        cfg.addAll(a.undo);
        armed = null;
        w.recompute();
      }
    }
    if (armed == null || armed!.token != p.token) throw RadioEditException('انتهت المهلة قبل التثبيت — رجع الجهاز لإعداده السابق', code: 'expired');
    armed = null;
    if (confirmReplyLost) {
      confirmReplyLost = false;
      connected = false;
      throw RadioEditException('انقطعت الجلسة قبل التثبيت — أعد المحاولة', code: 'net');
    }
  }

  @override
  Future<void> revert(RadioPending p) async {
    log.add('revert');
    w.log.add('$name revert');
    _need('revert');
    if (revertFails != null) throw revertFails!;
    final a = armed;
    if (a != null) {
      cfg.addAll(a.undo);
      armed = null;
      w.recompute();
    }
  }

  @override
  Future<bool?> saved() async => true;

  @override
  Future<bool> reconnect() async {
    connected = reachable;
    return connected;
  }

  @override
  Future<void> close() async => log.add('close');
}

/// وصلة ميكروتك قائمة: نقطة وصولٍ على 5500 بعرض 20 باسم «link-1»، ومحطّتها بقائمة مسحٍ 5400-5600.
LinkWorld rosLink({bool staViaLink = true, bool apViaLink = false, String staScan = '5400-5600'}) {
  final w = LinkWorld();
  w.ap = SimEnd(w, 'ap', isAp: true, viaLink: apViaLink, cfg: {
    'frequency': '5500',
    'channel-width': '20mhz',
    'band': '5ghz-a/n',
    'ssid': 'link-1',
    'scan-list': 'default',
    'tx-power-mode': 'default',
  });
  w.sta = SimEnd(w, 'sta', isAp: false, viaLink: staViaLink, cfg: {
    'frequency': '5500',
    'channel-width': '20mhz',
    'band': '5ghz-a/n',
    'ssid': 'link-1',
    'scan-list': staScan,
    'tx-power-mode': 'default',
  });
  w.recompute();
  w.tick(Duration(seconds: w.assocSeconds + 1));
  return w;
}

/// وصلة يوبيكويتي airOS 6 قائمة.
LinkWorld airLink({bool staViaLink = true}) {
  final w = LinkWorld();
  Map<String, String> cfg(String scanStatus, String scan) => {
        RadioEditPlanner.airFreq: '5500',
        RadioEditPlanner.airChanbw: '20',
        RadioEditPlanner.airIeee: '11naht20',
        RadioEditPlanner.airCwmMode: '0',
        RadioEditPlanner.airCwmEnable: '0',
        RadioEditPlanner.airForbias: '0',
        RadioEditPlanner.airTxPower: '20',
        RadioEditPlanner.airSsid: 'link-1',
        RadioEditPlanner.airScanStatus: scanStatus,
        RadioEditPlanner.airScanChannels: scan,
      };
  w.ap = SimEnd(w, 'ap', isAp: true, viaLink: false, cfg: cfg('disabled', ''), kind: RadioEditKind.airOs);
  w.sta = SimEnd(w, 'sta', isAp: false, viaLink: staViaLink, cfg: cfg('disabled', ''), kind: RadioEditKind.airOs);
  w.recompute();
  w.tick(Duration(seconds: w.assocSeconds + 1));
  return w;
}
