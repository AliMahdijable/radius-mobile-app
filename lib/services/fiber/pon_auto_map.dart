import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/network_devices_api.dart';
import '../../api/olt_fiber_reads.dart';
import '../../api/olt_profile.dart';
import '../../api/vsol_olt_api.dart';
import '../../models/network_device.dart';
import '../agent_net_presence.dart';
import '../auth_storage.dart';
import '../device_sweep_coordinator.dart';
import '../olt_name_cache.dart';
import '../permissions_service.dart';
import '../provider_service.dart';
import 'fiber_linker.dart';
import 'fiber_monitor.dart';
import 'fiber_onu.dart';
import 'fiber_store.dart';
import 'fiber_subs.dart';

/// مكان مشتركٍ عُرف تلقائيّاً من الأولت.
@immutable
class PonAutoPlace {
  const PonAutoPlace({required this.oltId, required this.key, required this.why});

  final int oltId;

  /// اسم الـONU على الأولت: `EPON0/3:7`.
  final String key;

  /// لماذا هو (كلمات [FiberLinker]): «نفس الماك بجلسته الحاليّة» · «اسم الجهاز على الأولت = يوزره» · «الجهاز نفسه يتّصل بيوزره».
  final String why;
}

/// «السكتر / PON» التلقائيّ (٢٩ نوفمبر — المالك على عرض «الـPON لمن لم يربط أجهزته بقراءةٍ هادئة للأولت»: «تمام ابني»).
///
/// منفذ الـPON لمشتركٍ لم يربطه الوكيل في «شبكة الألياف»: الجدول يقرأ أولتات الوكيل نفسها بإيقاعٍ هادئ ويطابق بقواعد
/// [FiberLinker] **الأكيدة وحدها** — اسم الـONU = يوزره، أو ماك جهازٍ خلفها = ماك جلسته، أو ماكها نفسها = ماك جلسته. المحتمل
/// (اسمٌ جزئيّ، ماكٌ بفرق ١–٣) لا يُعرض: «—» خيرٌ من منفذٍ خاطئ.
///
/// **قراءةٌ وحدها**: البنية والأسماء والماكات والأجهزة خلف كلّ ONU بقرّاء «شبكة الألياف» نفسها ([FiberMonitor.readDevicesOf]،
/// قواعد كلّ مصنّع فيها) — بلا [FiberMonitor] (يبلّغ الخادم بالأعطال ويرسل «رجع النت» للمشتركين)، ولا ضوء، ولا رفعٍ للخادم،
/// ولا ربطٍ يُحفظ. أولتٌ واحد في المرّة، كلّ [every]، ما دامت شاشة المشتركين بجدولها وعموده قائمةً ([hold]/[release] بعمرها —
/// لا مؤقّتٌ يتيم بعد إغلاقها) ورُسمت في آخر [wantedWindow] ([touch] مع كلّ رسم: تبويبٌ مخفيّ لا يُرسم فتتوقّف القراءة)؛
/// وتتنحّى للفحص الشامل ([DeviceSweep]). حسابٌ بلا أولت: قائمة الأجهزة تُسأل مرّةً كلّ [oltListEvery] فقط. خارج شبكة الوكيل
/// ([AgentNetPresence]، ومنه «وضع VPN») لا تقرأ شيئاً، وأولتٌ لا يجيب سؤالاً واحداً خلال [probeTimeout] يُترك لهذه الدورة — لا
/// انتظار مهل الجدول كاملاً على جهازٍ لا يصل (مراجعة d9).
///
/// النتيجة محفوظةٌ على الجهاز لكلّ حساب (العمود يمتلئ فور الفتح)، وأولتٌ تعذّرت قراءته يبقى على آخر ما عُرف عنه.
class PonAutoMap {
  PonAutoMap._();

  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static const every = Duration(minutes: 15);
  static const firstDelay = Duration(seconds: 20);
  static const oltListEvery = Duration(hours: 6);
  static const wantedWindow = Duration(minutes: 20);
  static const probeTimeout = Duration(milliseconds: 2500);

  @visibleForTesting
  static Future<List<NetworkDevice>> Function() devices = NetworkDevicesApi.list;

  /// يوزر ← ماك جلسته الحيّة.
  @visibleForTesting
  static Future<Map<String, String>> Function() sessionMacs = FiberSubs.sessionMacs;

  /// يوزر (بحروفٍ صغيرة) ← يوزره كما بالساس — لقاعدة «اسم الـONU = اليوزر».
  @visibleForTesting
  static Future<Map<String, String>> Function() usernames = _usernames;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static Future<Map<String, String>> _usernames() async =>
      {for (final e in (await FiberSubs.directory()).entries) e.key: e.value.username};

  /// أولت ← (متى قُرئ، يوزر ← مكانه).
  static final Map<int, ({DateTime at, Map<String, PonAutoPlace> places})> _byOlt = {};
  static Map<String, PonAutoPlace> _byUser = const {};
  static Map<int, String> _oltNames = const {};
  static List<NetworkDevice>? _olts;
  static DateTime? _oltsAt;
  static DateTime? _wantedAt;
  static Timer? _timer;
  static final Set<Object> _owners = Set<Object>.identity();
  static bool _debugRunning = false;
  static bool get _running => _owners.isNotEmpty || _debugRunning;
  static bool _busy = false;
  static Future<void>? _restoring;

  /// مكان المشترك إن عُرف.
  static PonAutoPlace? placeOf(String username) => _byUser[username.trim().toLowerCase()];

  static String? oltName(int id) => _oltNames[id];

  /// الأولتات التي عليها مشتركون عُرفوا.
  static Set<int> get olts => {for (final p in _byUser.values) p.oltId};

  /// رُسم الجدول بعموده الآن — رخيصةٌ، مع كلّ رسم.
  static void touch() => _wantedAt = clock();

  /// شاشة المشتركين بجدولها وعموده قائمة ([owner] = حالتها) — أوّل مالكٍ يبدأ المؤقّت. يُنادى مع كلّ رسمٍ (مجموعةٌ لا تتكرّر).
  static void hold(Object owner) {
    touch();
    if (!_owners.add(owner) || _owners.length > 1) return;
    unawaited(_restore());
    _timer?.cancel();
    _timer = Timer(firstDelay, _tick);
  }

  /// الشاشة أُغلقت — آخر مالكٍ يوقف المؤقّت (المعروف يبقى بالذاكرة).
  static void release(Object owner) {
    if (!_owners.remove(owner) || _owners.isNotEmpty) return;
    _timer?.cancel();
    _timer = null;
  }

  /// يوقف ويفرغ الذاكرة (تبديل الحساب/الشركة) — المحفوظ على الجهاز يبقى لصاحبه.
  static void halt() {
    _owners.clear();
    _debugRunning = false;
    _timer?.cancel();
    _timer = null;
    _byOlt.clear();
    _byUser = const {};
    _oltNames = const {};
    _olts = null;
    _oltsAt = null;
    _wantedAt = null;
    _restoring = null;
    _bump();
  }

  /// الخروج الحقيقيّ: ويمسح المحفوظ (يوزرات المشتركين لا تبقى بعد صاحبها).
  static Future<void> clear() async {
    halt();
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
        await p.remove(k);
      }
    } catch (_) {}
  }

  static void _bump() => version.value = version.value + 1;

  static Future<void> _tick() async {
    _timer = null;
    if (!_running) return;
    try {
      await runOnce();
    } finally {
      if (_owners.isNotEmpty && _timer == null) _timer = Timer(every, _tick);
    }
  }

  static bool _allowed() {
    if (!_running) return false;
    final w = _wantedAt;
    if (w == null || clock().difference(w) > wantedWindow) return false;
    if (!Perms.has('devices.monitor')) return false;
    if (ProviderService.parentIsZone || ProviderService.isFiberx) return false;
    if (AgentNetPresence.isOff) return false;
    return true;
  }

  /// دورةٌ واحدة: أولتات الحساب واحداً واحداً.
  @visibleForTesting
  static Future<void> runOnce() async {
    if (_busy || !_allowed()) return;
    _busy = true;
    try {
      await _restore();
      final olts = await _oltList();
      if (olts.isEmpty || !_allowed()) return;
      try {
        await FiberStore.ensureLoaded(); // المربوط لا يُقترح (FiberLinker يتخطّاه)
      } catch (_) {}
      final macs = await sessionMacs();
      final names = await usernames();
      for (final d in olts) {
        if (!_allowed() || DeviceSweep.suspended) break;
        final onus = await _readOlt(d);
        if (onus == null) continue; // تعذّرت ⇒ يبقى آخر ما عُرف عنه
        final layout = FiberStore.layout.value;
        // المربوط في «شبكة الألياف» على أيّ أولت لا يُقترح (FiberLinker يتخطّاه على أولته وحده).
        final linked = {
          for (final r in layout.onus.values)
            if ((r.username ?? '').trim().isNotEmpty) r.username!.trim().toLowerCase(),
        };
        final plan = FiberLinker.plan(
          oltId: d.id,
          onus: onus,
          layout: layout,
          sessionMacByUser: macs,
          knownUsernames: names,
        );
        _byOlt[d.id] = (
          at: clock(),
          places: {
            for (final s in plan.suggestions)
              if (s.sure && !linked.contains(s.username.trim().toLowerCase()))
                s.username.trim().toLowerCase(): PonAutoPlace(oltId: d.id, key: s.key, why: s.why),
          },
        );
        _reindex();
        await _persist();
      }
    } catch (_) {
      // أفضل جهد — الدورة القادمة تعيد
    } finally {
      _busy = false;
    }
  }

  /// أولتات الحساب (ما يفتح لوحة الأولت) — من قائمة الأجهزة، مرّةً كلّ [oltListEvery].
  static Future<List<NetworkDevice>> _oltList() async {
    final now = clock();
    final at = _oltsAt;
    if (_olts != null && at != null && now.difference(at) < oltListEvery) return _olts!;
    try {
      final list = await devices();
      final olts = [for (final d in list) if (OltProfile.fromDevice(d).opensOltPanel) d];
      _olts = olts;
      _oltsAt = now;
      _oltNames = Map.unmodifiable({
        for (final d in olts)
          if (d.name.trim().isNotEmpty) d.id: d.name.trim(),
      });
      final ids = {for (final d in olts) d.id};
      final gone = _byOlt.keys.where((id) => !ids.contains(id)).toList();
      if (gone.isNotEmpty) {
        gone.forEach(_byOlt.remove);
        await _persist();
      }
      _reindex();
      return olts;
    } catch (_) {
      return _olts ?? const [];
    }
  }

  /// قراءة أولتٍ واحد لما تحتاجه المطابقة — null حين لا تُقرأ (بلا community، لا جواب، جدولٌ ناقص).
  static Future<List<FiberOnuLive>?> _readOlt(NetworkDevice d) async {
    try {
      final b = FiberMonitor.backend;
      final community = await b.community(d);
      if (community == null) return null;
      final snmp = b.snmp(d, community);
      // سؤالٌ واحد بمهلةٍ قصيرة قبل الجدول: أولتٌ لا يصل (خارج الشبكة، واقع) يُترك لهذه الدورة على آخر ما عُرف.
      try {
        await snmp.get([OltFiberReads.sysUpTimeOid]).timeout(probeTimeout);
      } catch (_) {
        return null;
      }
      var profile = OltProfile.fromDevice(d);
      final s = await b.structure(d, community, profile, knownNames: await OltNameCache.get(d.id));
      if (s.profile.identified) profile = s.profile;
      if (s.isEmpty) return null;
      final names = await OltFiberReads.names(snmp, profile, s.onus) ?? const <int, String>{};
      var epon = const OltEponDetails();
      if (profile.readsVsolTables) {
        final ep = {for (final o in s.onus) if (o.technology == VsolPonTechnology.epon) o.ifIndex};
        if (ep.isNotEmpty) {
          final m = await OltFiberReads.vsolEponMacs(snmp, ep);
          if (m != null && m.isNotEmpty) epon = epon.copyWith(onuMacs: m, macsAt: clock());
        }
      }
      final dev = await FiberMonitor.readDevicesOf(snmp, profile, s, epon);
      var merged = s.withEponDetails(dev.epon);
      if (dev.gpon != null) merged = merged.withGponDetails(dev.gpon!, clock());
      return [for (final o in merged.onus) FiberOnuLive(onu: _named(o, names[o.ifIndex]))];
    } catch (_) {
      return null;
    }
  }

  static VsolOnu _named(VsolOnu o, String? name) {
    if (name == null || name.trim().isEmpty || (o.name?.isNotEmpty ?? false)) return o;
    return VsolOnu(
      ifIndex: o.ifIndex,
      slot: o.slot,
      ponPort: o.ponPort,
      onuId: o.onuId,
      online: o.online,
      mac: o.mac,
      technology: o.technology,
      name: name,
      serial: o.serial,
      learnedMacs: o.learnedMacs,
      learnedMacsReadAt: o.learnedMacsReadAt,
      learnedMacsComplete: o.learnedMacsComplete,
      speedMbps: o.speedMbps,
      rxBytes: o.rxBytes,
      txBytes: o.txBytes,
      reading: o.reading,
      readingAt: o.readingAt,
      vendor: o.vendor,
      module: o.module,
    );
  }

  /// يوزرٌ طابق أكيداً على أولتين ⇒ لا يُعرض (لا نختار).
  static void _reindex() {
    final by = <String, PonAutoPlace>{};
    final twice = <String>{};
    for (final e in _byOlt.values) {
      for (final p in e.places.entries) {
        final cur = by[p.key];
        if (cur != null && cur.oltId != p.value.oltId) {
          twice.add(p.key);
        } else {
          by[p.key] = p.value;
        }
      }
    }
    twice.forEach(by.remove);
    _byUser = Map.unmodifiable(by);
    _bump();
  }

  // ── المحفوظ على الجهاز ───────────────────────────────────────────────────────────────

  static const _prefix = 'fiber.ponauto.v1.';

  static Future<String> _key() async => '$_prefix${(await AuthStorage.readAdminId())?.trim() ?? ''}';

  static Future<void> _restore() => _restoring ??= () async {
        try {
          final p = await SharedPreferences.getInstance();
          final raw = p.getString(await _key());
          if (raw == null || raw.isEmpty) return;
          final j = jsonDecode(raw);
          if (j is! Map || j['v'] != 1 || j['olts'] is! Map) return;
          for (final e in (j['olts'] as Map).entries) {
            final id = int.tryParse('${e.key}');
            final v = e.value;
            if (id == null || v is! Map || _byOlt.containsKey(id)) continue;
            final at = DateTime.tryParse('${v['at']}');
            final places = <String, PonAutoPlace>{};
            for (final pe in ((v['p'] as Map?) ?? const {}).entries) {
              final x = pe.value;
              if (x is! List || x.length < 2) continue;
              places['${pe.key}'] = PonAutoPlace(oltId: id, key: '${x[0]}', why: '${x[1]}');
            }
            if (at != null) _byOlt[id] = (at: at, places: places);
          }
          _reindex();
        } catch (_) {/* محفوظٌ تالف — القراءة الحيّة في الطريق */}
      }();

  static Future<void> _persist() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        await _key(),
        jsonEncode({
          'v': 1,
          'olts': {
            for (final e in _byOlt.entries)
              '${e.key}': {
                'at': e.value.at.toUtc().toIso8601String(),
                'p': {for (final pe in e.value.places.entries) pe.key: [pe.value.key, pe.value.why]},
              },
          },
        }),
      );
    } catch (_) {}
  }

  @visibleForTesting
  static void debugReset() {
    halt();
    devices = NetworkDevicesApi.list;
    sessionMacs = FiberSubs.sessionMacs;
    usernames = _usernames;
    clock = DateTime.now;
    _busy = false;
  }

  /// للاختبار: يعمل بلا مؤقّت (الدورة بـ[runOnce]).
  @visibleForTesting
  static void debugStart() {
    _wantedAt = clock();
    _debugRunning = true;
  }

  @visibleForTesting
  static bool get debugTimerPending => _timer != null;
}
