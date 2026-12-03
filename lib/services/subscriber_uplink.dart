import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/device_probe_api.dart';
import '../core/util/bidi.dart';
import '../api/network_devices_api.dart';
import '../models/device_health.dart';
import '../models/fiber_network.dart';
import '../models/network_device.dart';
import '../models/subscriber.dart';
import 'fiber/fiber_store.dart';
import 'fiber/pon_auto_map.dart';
import 'merged_mode.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نوع ما يتّصل به المشترك: سكترٌ لاسلكيّ أو منفذ PON على الأولت.
enum UplinkKind { sector, pon }

/// ما تعرضه خليّة «السكتر / PON» لمشترك.
@immutable
class SubscriberUplink {
  const SubscriberUplink({required this.kind, required this.title, this.details = const [], required this.tip});

  final UplinkKind kind;

  /// السطر الأوّل: اسم السكتر (SSID) كما يبثّه، أو «PON 3».
  final String title;

  /// السطر الثاني للـPON مقاطعَ: «ONU 7» (ومعه اسم الأولت حين يكون عند الوكيل أكثر من أولت) — يُعرض كلّ مقطعٍ معزولاً
  /// ([isoJoin]): عزل السطر كلّه يجعله باتّجاه أوّله فيُقرأ اسم الأولت قبل «ONU 7».
  final List<String> details;

  /// السطر الثاني نصّاً (بلا عزل) — null حين لا سطر.
  String? get detail => details.isEmpty ? null : details.join(' · ');

  /// النصّ الكامل عند المرور: ما هو ومن أين جاء.
  final String tip;
}

/// «السكتر / PON» بجدول المشتركين على الحاسبة (٢٩ نوفمبر — المالك بصورة الجدول: «اضافة حقل اسم السكتر ssd امتصل عليه
/// المتشرك او البون للجهاز الضوئي في وضع الحاسوب»).
///
/// - **اللاسلكيّ:** اسم شبكة السكتر (SSID) الذي يتّصل به نانو المشترك — من فحص جهاز المشترك نفسه (airOS ‏`essid`، TP-Link
///   Pharos ‏`rootApSsid`، ميكروتك `ssid`)، أي بلا طلبٍ زائد على الجهاز ولا على السكتر. الراوتر المنزليّ والجهاز بوضع AP:
///   الاسم الذي عندهما اسم شبكتهما هما لا سكترٌ يتّصلان به ⇒ لا يُعرض.
/// - **الضوئيّ:** منفذ الـPON — الجهاز المربوط بيوزر المشترك في «شبكة الألياف» (`EPON0/3:7` ⇒ «PON 3» و«ONU 7»)، وإلّا ما
///   عرفته [PonAutoMap] من أولتات الوكيل بمطابقةٍ أكيدة (قراءةٌ هادئة كلّ ١٥ دقيقة ما دام الجدول ظاهراً — بلا مراقب الألياف
///   الذي يبلّغ عن الأعطال ويرسل «رجع النت»). جهاز المشترك الضوئيّ نفسه لا يعرف منفذه على الأولت.
/// - ما لا يُعرف «—» (لا تخمين).
class SubscriberUplinks {
  SubscriberUplinks._();

  /// يتغيّر حين يتغيّر ما يُعرض للـPON: ربط الألياف، أسماء الأولتات، أو مفتاح الشركة المفتوحة. (السكتر يتبع موجة الفحص.)
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  /// يوزر (بحروفٍ صغيرة) ← سجلّ جهازه بـ«شبكة الألياف».
  static Map<String, FiberOnuRecord> _byUser = const {};
  static FiberLayout? _indexed;

  /// الأولتات التي عليها أجهزةٌ مربوطة — اسم الأولت يُكتب بالسطر الثاني حين يكون أكثر من واحد.
  static Set<int> _olts = const {};
  static Map<int, String> _oltNames = const {};
  static bool _namesWanted = false;
  static Future<void>? _loading;
  static Future<void>? _namesLoading;

  /// مفتاح الشركة المفتوحة في «كل الشركات» — شبكة الألياف شبكة المفتوحة وحدها (كبطاقة صفحة المشترك).
  static String? _openKey;
  static bool _listening = false;

  /// للاختبار: قائمة الأجهزة (أسماء الأولتات).
  @visibleForTesting
  static Future<List<NetworkDevice>> Function() devices = NetworkDevicesApi.list;

  /// من الجدول حين يظهر العمود — يحمّل ربط الألياف مرّةً بالجلسة (لا شيء إن كان محمَّلاً).
  static Future<void> ensureLoaded() {
    if (!_listening) {
      _listening = true;
      FiberStore.layout.addListener(_reindex);
      MergedMode.active.addListener(_refreshOpenKey);
      PonAutoMap.version.addListener(_bump);
    }
    // المطابقة التلقائيّة: مطلوبةٌ ما دام الجدول بعموده يُرسم (مؤقّتها بعمر الشاشة — PonAutoMap.hold).
    PonAutoMap.touch();
    return _loading ??= _load();
  }

  static Future<void> _load() async {
    await _refreshOpenKey();
    try {
      await FiberStore.ensureLoaded();
    } catch (_) {/* بلا ربطٍ محفوظ: السكتر وحده */}
    _reindex();
  }

  static Future<void> _refreshOpenKey() async {
    String? k;
    try {
      k = await MergedMode.openKey();
    } catch (_) {}
    if (k != _openKey) {
      _openKey = k;
      _bump();
    }
  }

  static void _bump() => version.value = version.value + 1;

  /// يعيد بناء الفهرس من التخطيط الحاليّ (يُستدعى عند كلّ تغيّرٍ فيه).
  static void _reindex() {
    final l = FiberStore.layout.value;
    if (identical(l, _indexed)) return;
    _indexed = l;
    final by = <String, FiberOnuRecord>{};
    for (final r in l.onus.values) {
      final u = r.username?.trim().toLowerCase() ?? '';
      if (u.isEmpty || _parseKey(r.key) == null) continue;
      final cur = by[u];
      // يوزرٌ بجهازين (لا يحدث بالربط — يحرّر اليوزر من غيره): الأحدث ربطاً.
      if (cur == null || _newer(r, cur)) by[u] = r;
    }
    _byUser = Map.unmodifiable(by);
    _olts = {for (final r in by.values) r.oltId};
    _bump();
    if (_olts.isNotEmpty && !_namesWanted) {
      _namesWanted = true;
      unawaited(_loadNames());
    }
  }

  static bool _newer(FiberOnuRecord a, FiberOnuRecord b) {
    final x = a.linkedAt, y = b.linkedAt;
    if (x == null) return false;
    return y == null || x.isAfter(y);
  }

  /// أسماء الأولتات من قائمة الأجهزة — مرّةً بالجلسة، وحين يوجد ربطٌ أصلاً (حسابٌ بلا ألياف لا يُسأل).
  static Future<void> _loadNames() => _namesLoading ??= () async {
        try {
          final list = await devices();
          _oltNames = Map.unmodifiable({
            for (final d in list)
              if (d.name.trim().isNotEmpty) d.id: d.name.trim(),
          });
          _bump();
        } catch (_) {
          _namesLoading = null; // يعاد بالمرّة القادمة
          _namesWanted = false;
        }
      }();

  /// يُفرغ عند تبديل الحساب/الشركة ([SessionManager]) — لا يرى الحساب التالي ربط سابقه ولا أسماء أولتاته.
  static void reset() {
    _byUser = const {};
    _indexed = null;
    _olts = const {};
    _oltNames = const {};
    _namesWanted = false;
    _loading = null;
    _namesLoading = null;
    _openKey = null;
    PonAutoMap.halt();
    _bump();
  }

  @visibleForTesting
  static void debugReset() {
    reset();
    if (_listening) {
      FiberStore.layout.removeListener(_reindex);
      MergedMode.active.removeListener(_refreshOpenKey);
      PonAutoMap.version.removeListener(_bump);
      _listening = false;
    }
    devices = NetworkDevicesApi.list;
  }

  @visibleForTesting
  static Future<void> debugSettle() async {
    await _loading;
    await _namesLoading;
  }

  // ── ما يُعرض ──────────────────────────────────────────────────────────────────────────

  /// للمشترك: سكتره من فحص جهازه، وإلّا منفذه من «شبكة الألياف»، وإلّا null («—»).
  static SubscriberUplink? of(Subscriber s) {
    final snap = DeviceProbeApi.peek(username: s.username, ip: s.ipAddress?.trim(), company: s.companyKey)?.snap;
    return sectorOf(snap) ?? ponOf(s);
  }

  /// السكتر من لقطة جهاز المشترك — نانو/CPE بوضع المحطّة وحده.
  static SubscriberUplink? sectorOf(DeviceHealthSnapshot? snap) {
    if (snap == null || snap.kind != DeviceKind.ubiquiti) return null;
    final u = snap.ubnt;
    if (u == null || u.isRouter) return null;
    // ap / ap-ptmp / ap-ptp…: الجهاز نفسه يبثّ — اسمه اسم شبكته لا سكترٌ يتّصل به.
    if (u.mode.trim().toLowerCase().startsWith('ap')) return null;
    final ssid = u.ssid.trim();
    if (ssid.isEmpty) return null;
    return SubscriberUplink(kind: UplinkKind.sector, title: ssid, tip: tl('السكتر (SSID) الذي يتّصل به جهاز المشترك: {0}', [iso(ssid)]));
  }

  /// منفذ الـPON — للشركة المفتوحة وحدها: المربوط في «شبكة الألياف» أوّلاً (اختيار الوكيل)، ثمّ المطابقة التلقائيّة.
  static SubscriberUplink? ponOf(Subscriber s) {
    final k = s.companyKey;
    if (k != null && k != _openKey) return null;
    final u = s.username.trim().toLowerCase();
    final r = _byUser[u];
    final a = r == null ? PonAutoMap.placeOf(u) : null;
    final oltId = r?.oltId ?? a?.oltId;
    final p = _parseKey(r?.key ?? a?.key ?? '');
    if (oltId == null || p == null) return null;
    final olt = _oltNames[oltId] ?? PonAutoMap.oltName(oltId);
    final where = olt == null ? '' : tl(' على «{0}»', [olt]);
    final multi = {..._olts, ...PonAutoMap.olts}.length > 1;
    return SubscriberUplink(
      kind: UplinkKind.pon,
      title: p.pon,
      details: [p.onu, if (multi && olt != null) olt],
      tip: r != null
          ? tl('منفذ {0} · {1}{2} — من ربط جهاز المشترك بـ«شبكة الألياف»', [iso(p.pon), iso(p.onu), where])
          : tl('منفذ {0} · {1}{2} — عُرف تلقائيّاً من الأولت: {3}', [iso(p.pon), iso(p.onu), where, a!.why]),
    );
  }

  /// `EPON0/3:7` ⇒ («PON 3»، «ONU 7»)؛ وبطاقةٌ غير الصفر ⇒ «PON 1/3». null لما لا يُفهم.
  static ({String pon, String onu})? _parseKey(String key) {
    final m = RegExp(r'^[EG]PON(\d+)/(\d+):(\d+)$', caseSensitive: false).firstMatch(key.trim());
    if (m == null) return null;
    final slot = int.parse(m.group(1)!);
    final port = int.parse(m.group(2)!);
    return (pon: slot == 0 ? 'PON $port' : 'PON $slot/$port', onu: 'ONU ${int.parse(m.group(3)!)}');
  }

  @visibleForTesting
  static ({String pon, String onu})? debugParseKey(String key) => _parseKey(key);
}
