import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'alerts_page.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «تنبيهات أجهزتي» (٤ نوفمبر — الخادم server/agentAlerts.js): «طفى/رجع» لأجهزة شبكة الوكيل يقرّرها الخادم من جولات هذا التطبيق على
/// شبكته (probe-results) ومن نبضه عبر VPN لمن ربطه وفعّل «الاتصال العكسي»، مجمَّعةً (الشبكة كلّها/البرج) وبإشعارٍ يتجاوز ساعات الهدوء.
/// حين يعمل الخادم لهذه الشركة يسكت تنبيه الهاتف المحلّيّ ([shouldFireLocalAlerts]) — لا إشعاران للانطفاء نفسه.

class AgentAlertDevice {
  const AgentAlertDevice(
      {required this.id, required this.name, this.type, this.place, this.sinceMs, this.untilMs, this.checkedMs, this.confirmMs});
  final int id;
  final String name;
  final String? type;

  /// «برج «النصر»» أو «منطقة «الحيّ»» — كما يسمّيها الخادم
  final String? place;
  final int? sinceMs;

  /// المتذبذب: مسكوتٌ عنه حتى
  final int? untilMs;

  /// «طافٍ عند آخر فحص»: متى رُصد طافياً آخر مرّة — null: لا يُعرف (الخادم أُعيد تشغيله بعدها)
  final int? checkedMs;

  /// «لا يستجيب — نتأكّد منه» (خادم ٢٠ ديسمبر): متى يُحسم «انقطع» إن بقي بلا استجابة (دقيقةٌ من أوّل فشل)
  final int? confirmMs;

  static AgentAlertDevice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    if (id == null) return null;
    return AgentAlertDevice(
      id: id,
      name: '${j['name'] ?? '#$id'}',
      type: j['type']?.toString(),
      place: j['place']?.toString(),
      sinceMs: (j['since_ms'] as num?)?.toInt(),
      untilMs: (j['until_ms'] as num?)?.toInt(),
      checkedMs: (j['checked_ms'] as num?)?.toInt(),
      confirmMs: (j['confirm_ms'] as num?)?.toInt(),
    );
  }
}

/// هل يفحص الخادم شبكتك عن بُعد؟ (heartbeat.remoteOf بالخادم)
class AgentAlertRemote {
  const AgentAlertRemote(
      {required this.on, this.why, this.via, this.healthy = false, this.lastMs, this.auto = false, this.backup = false});
  final bool on;

  /// off · vpn_off · not_linked · own · template · reverse_off · user_off (أطفأ «المراقبة الدائمة» بنفسه — خادم ٢٠ ديسمبر)
  final String? why;
  final String? via;
  final bool healthy;
  final int? lastMs;

  /// تُراقَب تلقائيّاً (نفق شركتك يصل شبكتك) بلا أن تشغّلها بنفسك
  final bool auto;

  /// نفق شركتك ساقطٌ الآن والخادم يفحصها بملفّك الخاصّ احتياطاً
  final bool backup;

  static AgentAlertRemote? fromJson(Object? j) {
    if (j is! Map) return null;
    return AgentAlertRemote(
      on: j['on'] == true,
      why: j['why']?.toString(),
      via: j['via']?.toString(),
      healthy: j['healthy'] == true,
      lastMs: (j['last_ms'] as num?)?.toInt(),
      auto: j['auto'] == true,
      backup: j['backup'] == true,
    );
  }

  /// «المراقبة الدائمة» تُشغَّل بنقرة (خادم ٢٠ ديسمبر): للخادم طريقٌ إلى شبكتك (نفق شركتك، أو ملفّك/قالب شركتك) ولم تُشغَّل بعد أو
  /// أطفأتَها بنفسك.
  bool get canEnable => !on && via != null && (why == 'reverse_off' || why == 'user_off');

  /// الطريق بيوزر الـVPN الخاصّ بك (ملفّك أو قالب شركتك): اتّصالٌ دائم به قد يقطع دخولك أنت إن كان يوزرك نفسه
  bool get viaOwnUser => via == 'own' || via == 'template';

  /// «ربط VPN» يحلّها (اربط شبكتك) — زرٌّ إليها. ما يُشغَّل بنقرةٍ ([canEnable]) لا يحتاجها.
  bool get fixableInVpn => why == 'not_linked' || (why == 'reverse_off' && via == null);

  /// سطرٌ للوكيل بكلماتٍ يفهمها
  String get text {
    if (on) return healthy ? 'والخادم يفحصها عبر الـVPN كلّ دقيقة وأنت بعيد' : 'والخادم يفحصها عبر الـVPN — النفق يعيد الاتّصال الآن';
    if (canEnable) return 'شغّل «المراقبة الدائمة» أعلى الشاشة ليفحصها الخادم كلّ دقيقة وأنت بعيد عن شبكتك';
    switch (why) {
      case 'reverse_off':
        return 'فعّل «الاتصال العكسي» في «ربط VPN» ليفحصها الخادم وأنت بعيد عن شبكتك';
      case 'not_linked':
        return 'اربط VPN بنظامنا ليفحصها الخادم وأنت بعيد عن شبكتك';
      case 'own':
      case 'template':
        return 'الخادم لا يفحصها عبر يوزر الـVPN الخاصّ بك: اتّصالٌ دائم به يقفل دخولك أنت — تُراقَب من هاتفك وأنت على شبكتك';
      default:
        return 'الفحص عن بُعد غير مفتوح لحسابك بعد — تُراقَب من هاتفك وأنت على شبكتك';
    }
  }
}

class AgentAlertsStatus {
  const AgentAlertsStatus({
    required this.available,
    this.dryRun = false,
    this.enabled = true,
    this.notifyUp = true,
    this.canUse = false,
    this.canEdit = false,
    this.remote,
    this.devices = 0,
    this.monitored = 0,
    this.down = const [],
    this.downStale = const [],
    this.quiet = const [],
    this.networkDown = false,
    this.lastAppMs,
    this.lastVpnMs,
    this.lastMtMs,
    this.watchMode,
    this.watchOk = false,
    this.phones,
    this.suspects = const [],
    this.reachTotal,
    this.reachReached,
    this.unreached = const [],
    this.lastCheckMs,
    this.watchWhy,
    this.lastDeskMs,
    this.deskSource = false,
  });

  final bool available;
  final bool dryRun;
  final bool enabled;
  final bool notifyUp;
  final bool canUse;
  final bool canEdit;
  final AgentAlertRemote? remote;
  final int devices;
  final int monitored;
  /// طافيةٌ **الآن**: رُصد فشلها خلال ربع ساعة (الخادم — ١١ نوفمبر)
  final List<AgentAlertDevice> down;

  /// كانت طافيةً عند آخر فحص ولم يقسها أحدٌ بعدها (الوكيل خارج شبكته والخادم لا يفحصها) — ليست دعوى عن الآن. خادمٌ أقدم لا
  /// يرسلها (كلّها في [down]).
  final List<AgentAlertDevice> downStale;
  final List<AgentAlertDevice> quiet;
  final bool networkDown;
  final int? lastAppMs;
  final int? lastVpnMs;

  /// آخر بلاغٍ من راوتر الوكيل («الإنذار الفوريّ من المايكروتك» — ١٢ ديسمبر)
  final int? lastMtMs;

  /// سطر المراقبة أعلى الشاشة (١٧ ديسمبر): router (راوترك ٢٤ ساعة) · server (الخادم عبر VPN) · app (تطبيقك وحده) — null: خادمٌ أقدم
  final String? watchMode;

  /// router: نبضته حديثة · server: النفق قائم · app: تطبيقك يقيس الآن
  final bool watchOk;

  /// كم هاتفاً يستلم هذه التنبيهات (المدير + الموظّف بمفتاحه + هواتف الحساب) — null: لا يُعرف (خادمٌ أقدم أو تعذّر)
  final int? phones;

  /// لا تستجيب ولم تُحسم بعد («نتأكّد منها») — خادم ٢٠ ديسمبر؛ قبله فارغة
  final List<AgentAlertDevice> suspects;

  /// كم جهازاً يصله الخادم عبر الـVPN (خلال أسبوع) من كلّ أجهزتك — null: خادمٌ أقدم
  final int? reachTotal;
  final int? reachReached;

  /// أسماء ما لا يصله الخادم (خمسةٌ على الأكثر)
  final List<String> unreached;

  /// آخر فحصٍ من أيّ مصدر (تطبيقك، الخادم، راوترك) — null: خادمٌ أقدم ([lastSeenMs] يحسبه ممّا يعرف)
  final int? lastCheckMs;

  /// سبب «الخادم لا يراقب» حين النفق قائم: no_reach (لا يصل جهازاً واحداً من أجهزتك)
  final String? watchWhy;

  /// آخر بلاغٍ من برنامج الحاسبة وهو يراقب بالخلفيّة (`client: desk` — ٢٠ ديسمبر) — null: خادمٌ أقدم، أو لا حاسبة بلّغت
  final int? lastDeskMs;

  /// الخادم يعدّ دفعة الحاسبة مصدراً مستقلّاً عن الهاتف (لكلّ مصدرٍ ما يصله) — بلا ذلك لا تراقب الحاسبة بالخلفيّة ([DeskDeviceWatch])
  final bool deskSource;

  /// حاسبة الوكيل تراقب الآن: بلاغها ضمن حداثة «تطبيقك يقيس» عند الخادم (٣ دقائق)
  bool deskFreshAt(DateTime now) =>
      lastDeskMs != null && now.millisecondsSinceEpoch - lastDeskMs! < const Duration(minutes: 3).inMilliseconds;

  /// آخر فحصٍ عرفناه من أيّ مصدر
  int? get lastSeenMs {
    if (lastCheckMs != null) return lastCheckMs;
    final all = [lastAppMs, lastVpnMs, lastMtMs].whereType<int>();
    return all.isEmpty ? null : all.reduce((a, b) => a > b ? a : b);
  }

  /// المراقبة الدائمة (والتطبيق مغلق): راوترك أو الخادم — من الحقل الجديد، وإلّا ممّا عرفناه قبله
  bool get alwaysWatched {
    final m = watchMode;
    if (m != null) return m == 'router' || m == 'server';
    return (remote?.on ?? false) ||
        (lastMtMs != null && DateTime.now().millisecondsSinceEpoch - lastMtMs! < const Duration(minutes: 3).inMilliseconds);
  }

  static const off = AgentAlertsStatus(available: false);

  factory AgentAlertsStatus.fromJson(Map<String, dynamic> j) {
    List<AgentAlertDevice> list(Object? v) =>
        v is List ? v.map(AgentAlertDevice.fromJson).whereType<AgentAlertDevice>().toList() : const [];
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return AgentAlertsStatus(
      available: j['available'] == true,
      dryRun: j['dry_run'] == true,
      enabled: j['enabled'] != false,
      notifyUp: j['notify_up'] != false,
      canUse: j['can_use'] == true,
      canEdit: j['can_edit'] == true,
      remote: AgentAlertRemote.fromJson(j['remote']),
      devices: n(j['devices']),
      monitored: n(j['monitored']),
      down: list(j['down']),
      downStale: list(j['down_stale']),
      quiet: list(j['quiet']),
      networkDown: j['network_down'] == true,
      lastAppMs: (j['last_app_ms'] as num?)?.toInt(),
      lastVpnMs: (j['last_vpn_ms'] as num?)?.toInt(),
      lastMtMs: (j['last_mt_ms'] as num?)?.toInt(),
      watchMode: j['watch'] is Map ? (j['watch'] as Map)['mode']?.toString() : null,
      watchOk: j['watch'] is Map && (j['watch'] as Map)['ok'] == true,
      phones: (j['phones'] as num?)?.toInt(),
      suspects: list(j['suspects']),
      reachTotal: j['vpn_reach'] is Map ? ((j['vpn_reach'] as Map)['total'] as num?)?.toInt() : null,
      reachReached: j['vpn_reach'] is Map ? ((j['vpn_reach'] as Map)['reached'] as num?)?.toInt() : null,
      unreached: j['vpn_reach'] is Map && (j['vpn_reach'] as Map)['unreached'] is List
          ? [
              for (final x in (j['vpn_reach'] as Map)['unreached'] as List)
                if (x is Map && x['name'] != null) '${x['name']}',
            ]
          : const [],
      lastCheckMs: (j['last_check_ms'] as num?)?.toInt(),
      watchWhy: j['watch_why']?.toString(),
      lastDeskMs: (j['last_desk_ms'] as num?)?.toInt(),
      deskSource: j['desk_source'] == true,
    );
  }
}

/// جهازٌ بأهمّيّته («الإعدادات» ⇐ أهمّيّة الأجهزة — ١٧ ديسمبر): important (يُقال انقطاعه بعد ٥ث ورجوعه وحده) · normal (رجوعه يُجمع
/// حتى يرجع كلّ ما انقطع) · mute (يُقاس ويُسجَّل بلا إشعار). state: up · down · stale (لم يُفحص منذ checkedMs) · never.
class AgentAlertDeviceLevel {
  const AgentAlertDeviceLevel({
    required this.id,
    required this.name,
    required this.level,
    required this.levelDefault,
    this.type,
    this.place,
    this.levelSet = false,
    this.state = 'never',
    this.sinceMs,
    this.checkedMs,
  });
  final int id;
  final String name;
  final String? type;
  final String? place;
  final String level;
  final String levelDefault;
  final bool levelSet;
  final String state;
  final int? sinceMs;
  final int? checkedMs;

  static const levels = ['important', 'normal', 'mute'];

  static AgentAlertDeviceLevel? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    if (id == null) return null;
    String lv(Object? v, String d) => levels.contains('$v') ? '$v' : d;
    return AgentAlertDeviceLevel(
      id: id,
      name: '${j['name'] ?? '#$id'}',
      type: j['type']?.toString(),
      place: j['place']?.toString(),
      level: lv(j['level'], 'normal'),
      levelDefault: lv(j['level_default'], 'normal'),
      levelSet: j['level_set'] == true,
      state: '${j['state'] ?? 'never'}',
      sinceMs: (j['since_ms'] as num?)?.toInt(),
      checkedMs: (j['checked_ms'] as num?)?.toInt(),
    );
  }

  AgentAlertDeviceLevel withLevel(String l) => AgentAlertDeviceLevel(
        id: id, name: name, type: type, place: place, level: l, levelDefault: levelDefault, levelSet: l != levelDefault,
        state: state, sinceMs: sinceMs, checkedMs: checkedMs);
}

class AgentAlertEvent {
  const AgentAlertEvent({required this.id, required this.kind, this.title, this.detail, this.devices = const [], this.source, this.push = 'none', this.atMs});
  final int id;

  /// down · up · tower_down · tower_up · network_down · network_up · flap · blip
  /// + راوتر الوكيل (١٢ ديسمبر): router_down · router_up · router_flap · router_blip
  /// + القراءات vital_* · الأولت olt_power(_ok) وolt_new · «تجربة التنبيه» test
  final String kind;
  final String? title;
  final String? detail;
  final List<int> devices;
  final String? source;

  /// sent · failed · none · dry · off
  final String push;
  final int? atMs;

  bool get isUp =>
      kind == 'up' || kind == 'tower_up' || kind == 'network_up' || kind == 'router_up' || kind == 'olt_power_ok';

  static AgentAlertEvent? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    if (id == null) return null;
    final d = j['devices'];
    return AgentAlertEvent(
      id: id,
      kind: '${j['kind'] ?? ''}',
      title: j['title']?.toString(),
      detail: j['detail']?.toString(),
      devices: d is List ? d.map((x) => (x as num?)?.toInt()).whereType<int>().toList() : const [],
      source: j['source']?.toString(),
      push: '${j['push'] ?? 'none'}',
      atMs: (j['at_ms'] as num?)?.toInt(),
    );
  }
}

/// «القراءات الحسّاسة» (المرحلة ٢ — server/agentVitals.js): حدود الوكيل.
class AgentVitalSettings {
  const AgentVitalSettings({
    this.enabled = true,
    this.voltOn = true,
    this.cpuMax = 90,
    this.tempMax = 80,
    this.voltDropPct = 15,
    this.signalDropDb = 8,
    this.signalMin = -80,
    this.ccqMin = 50,
  });
  final bool enabled;

  /// مفتاح الكهرباء وحدها (٦ نوفمبر — المالك: «قسم الكهرباء… يكون توكل»): مطفأ ⇒ لا إشعار نزولٍ ولا «رجعت»؛ القراءة تستمرّ.
  final bool voltOn;
  final int cpuMax, tempMax, voltDropPct, signalDropDb, signalMin, ccqMin;

  static AgentVitalSettings fromJson(Object? j) {
    if (j is! Map) return const AgentVitalSettings();
    int n(String k, int d) => (j[k] as num?)?.toInt() ?? d;
    return AgentVitalSettings(
      enabled: j['enabled'] != false,
      voltOn: j['volt_on'] != false,
      cpuMax: n('cpu_max', 90),
      tempMax: n('temp_max', 80),
      voltDropPct: n('volt_drop_pct', 15),
      signalDropDb: n('signal_drop_db', 8),
      signalMin: n('signal_min', -80),
      ccqMin: n('ccq_min', 50),
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'volt_on': voltOn,
        'cpu_max': cpuMax,
        'temp_max': tempMax,
        'volt_drop_pct': voltDropPct,
        'signal_drop_db': signalDropDb,
        'signal_min': signalMin,
        'ccq_min': ccqMin,
      };

  AgentVitalSettings copyWith({bool? enabled, bool? voltOn, int? cpuMax, int? tempMax, int? voltDropPct, int? signalDropDb, int? signalMin, int? ccqMin}) =>
      AgentVitalSettings(
        enabled: enabled ?? this.enabled,
        voltOn: voltOn ?? this.voltOn,
        cpuMax: cpuMax ?? this.cpuMax,
        tempMax: tempMax ?? this.tempMax,
        voltDropPct: voltDropPct ?? this.voltDropPct,
        signalDropDb: signalDropDb ?? this.signalDropDb,
        signalMin: signalMin ?? this.signalMin,
        ccqMin: ccqMin ?? this.ccqMin,
      );
}

/// مقياسٌ في الإنذار الآن: volt · temp · cpu · signal · ccq.
class AgentVitalAlert {
  const AgentVitalAlert(
      {required this.id, required this.name, required this.metric, this.place, this.value, this.base, this.sinceMs, this.lastMs, this.stale = false});
  final int id;
  final String name;
  final String metric;
  final String? place;
  final double? value;
  final double? base;
  final int? sinceMs;

  /// آخر قراءةٍ وصلت (١٧ ديسمبر) — null: لا تُعرف (الخادم أُعيد تشغيله بعدها)
  final int? lastMs;

  /// بلا قراءةٍ منذ ٣٠ د ⇒ «لم يُقرأ منذ…» لا «الآن»
  final bool stale;

  static AgentVitalAlert? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    if (id == null) return null;
    return AgentVitalAlert(
      id: id,
      name: '${j['name'] ?? '#$id'}',
      metric: '${j['metric'] ?? ''}',
      place: j['place']?.toString(),
      value: (j['value'] as num?)?.toDouble(),
      base: (j['base'] as num?)?.toDouble(),
      sinceMs: (j['since_ms'] as num?)?.toInt(),
      lastMs: (j['last_ms'] as num?)?.toInt(),
      stale: j['stale'] == true,
    );
  }
}

/// الكهرباء بالفولت لجهازٍ له معدّل (المالك ٤ نوفمبر: «مفروض توضح كم يعني للنسبه»): فولتيّته الطبيعيّة وحدّ تنبيهه.
class AgentVitalPower {
  const AgentVitalPower({required this.id, required this.name, required this.base, required this.alertBelow, this.place, this.value, this.alert = false});
  final int id;
  final String name;
  final String? place;
  final double base;
  final double alertBelow;
  final double? value;
  final bool alert;

  static AgentVitalPower? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = (j['id'] as num?)?.toInt();
    final base = (j['base'] as num?)?.toDouble();
    final below = (j['alert_below'] as num?)?.toDouble();
    if (id == null || base == null || below == null) return null;
    return AgentVitalPower(
      id: id,
      name: '${j['name'] ?? '#$id'}',
      place: j['place']?.toString(),
      base: base,
      alertBelow: below,
      value: (j['value'] as num?)?.toDouble(),
      alert: j['state'] == 'alert',
    );
  }
}

class AgentVitalsStatus {
  const AgentVitalsStatus({
    required this.available,
    this.dryRun = false,
    this.settings = const AgentVitalSettings(),
    this.canUse = false,
    this.canEdit = false,
    this.watched = 0,
    this.alerts = const [],
    this.power = const [],
    this.powerLearning = 0,
    this.preset,
    this.presets = const {},
  });
  final bool available;
  final bool dryRun;
  final AgentVitalSettings settings;

  /// درجة الحدود (١٧ ديسمبر): quiet · medium · sensitive · custom — null: خادمٌ أقدم
  final String? preset;

  /// حدود كلّ درجة كما يحفظها الخادم
  final Map<String, AgentVitalSettings> presets;

  /// الكهرباء بالفولت لكلّ جهازٍ له معدّل، وكم جهازاً يتعلّم معدّله بعد
  final List<AgentVitalPower> power;
  final int powerLearning;
  final bool canUse;
  final bool canEdit;

  /// مقاييس تحت المراقبة (جهاز × مقياس)
  final int watched;
  final List<AgentVitalAlert> alerts;

  static const off = AgentVitalsStatus(available: false);

  factory AgentVitalsStatus.fromJson(Map<String, dynamic> j) {
    final a = j['alerts'];
    final p = j['power'];
    return AgentVitalsStatus(
      available: j['available'] == true,
      dryRun: j['dry_run'] == true,
      settings: AgentVitalSettings.fromJson(j['settings']),
      canUse: j['can_use'] == true,
      canEdit: j['can_edit'] == true,
      watched: (j['watched'] as num?)?.toInt() ?? 0,
      alerts: a is List ? a.map(AgentVitalAlert.fromJson).whereType<AgentVitalAlert>().toList() : const [],
      power: p is List ? p.map(AgentVitalPower.fromJson).whereType<AgentVitalPower>().toList() : const [],
      powerLearning: (j['power_learning'] as num?)?.toInt() ?? 0,
      preset: j['preset']?.toString(),
      presets: j['presets'] is Map
          ? {
              for (final e in (j['presets'] as Map).entries)
                if (e.value is Map) '${e.key}': AgentVitalSettings.fromJson(e.value),
            }
          : const {},
    );
  }
}

class AgentAlertsApi {
  AgentAlertsApi._();

  /// آخر حالٍ قُرئ لهذه الشركة — زرّ التنبيهات بقسم الأجهزة وإسكات تنبيه الهاتف المحلّيّ
  static AgentAlertsStatus? cached;

  /// الخادم يقرّر «طفى/رجع» لهذه الشركة ⇒ لا تنبيهٌ محلّيّ من الهاتف للانطفاء نفسه (إشعاران لحدثٍ واحد).
  static bool get serverActive => cached?.available == true && cached!.enabled;
  static bool shouldFireLocalAlerts() => !serverActive;

  /// شركةٌ أخرى فُتحت ⇒ حالها يُقرأ من جديد (لا يُسكت تنبيهها بحال غيرها)
  static void forget() {
    cached = null;
    vitalsCached = null;
  }

  /// شركة الصفّ بـ«كل الشركات» (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل… ضيفوها وعمموها»): مفتاحٌ ⇒ النداء
  /// موجَّهٌ لها صراحةً ([CompanyRoute.explicit] — الخادم companyRoutingAllow agent-alerts-*)؛ null ⇒ بلا خياراتٍ كما كان حرفاً.
  static Options? _via(String? companyKey) => companyKey == null ? null : CompanyRoute.explicit(companyKey);

  static String _msg(Object e, String fallback) {
    if (e is DioException) {
      final d = e.response?.data;
      if (d is Map && d['message'] != null) return '${d['message']}';
    }
    return fallback;
  }

  /// null = تعذّر (شبكة/خادم)؛ [AgentAlertsStatus.off] = غير مفتوحٍ لحسابك أو لا صلاحيّة.
  /// [companyKey] (شركةٌ أخرى بـ«كل الشركات») ⇒ حالها وحدها — لا يمسّ [cached] (حال المفتوحة التي تُسكت تنبيه الهاتف المحلّيّ).
  static Future<AgentAlertsStatus?> status({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/agent-alerts/status', options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) {
        final st = AgentAlertsStatus.fromJson(Map<String, dynamic>.from(d));
        if ((companyKey ?? CompanyRoute.currentKey) == null) cached = st;
        return st;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 403) {
        if ((companyKey ?? CompanyRoute.currentKey) == null) cached = AgentAlertsStatus.off;
        return AgentAlertsStatus.off;
      }
      if (kDebugMode) debugPrint('⚠️ agent-alerts status: ${e.message}');
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ agent-alerts status: $e');
    }
    return null;
  }

  /// «المراقبة الدائمة» بنقرة (خادم ٢٠ ديسمبر — مستقلّةٌ عن «الاتصال العكسي»). unsupported: خادمٌ أقدم لا يعرف المسار (404، أو
  /// بوّابة شركةٍ تبتلعه بردٍّ بلا data) ⇒ الواجهة ترشد للإعدادات كما كانت.
  static Future<({bool ok, bool unsupported, String? message})> setWatch(bool on, {String? companyKey}) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/agent-alerts/watch', data: {'on': on}, options: _via(companyKey));
      final d = r.data?['data'];
      final known = d is Map && d['on'] is bool;
      return (ok: r.data?['success'] == true && known, unsupported: !known, message: r.data?['message']?.toString());
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      return (ok: false, unsupported: code == 404 || code == 405, message: _msg(e, 'تعذّر الآن — حاول بعد قليل'));
    } catch (e) {
      return (ok: false, unsupported: false, message: 'تعذّر الآن — حاول بعد قليل');
    }
  }

  /// «جرّب التنبيه»: إشعارٌ تجريبيّ الآن بالطريق نفسه — الخادم يقول كم هاتفاً استلمه (مرّةٌ بالدقيقة).
  static Future<({bool ok, int sent, String? message})> testAlert({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/agent-alerts/test', options: _via(companyKey));
      final d = r.data?['data'];
      final known = r.data?['success'] == true && d is Map;
      return (
        ok: known,
        sent: known ? ((d['sent'] as num?)?.toInt() ?? 0) : 0,
        message: known ? (r.data?['message']?.toString()) : 'حدّث التطبيق أو أعد المحاولة لاحقاً — التجربة غير متاحةٍ الآن',
      );
    } catch (e) {
      return (ok: false, sent: 0, message: _msg(e, 'تعذّر الآن — حاول بعد قليل'));
    }
  }

  /// «أعد التنبيه»: يرفع سكوت «ينقطع ويعود» عن جهاز.
  static Future<({bool ok, String? message})> unquiet(int deviceId, {String? companyKey}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/agent-alerts/unquiet', data: {'device_id': deviceId}, options: _via(companyKey));
      final ok = r.data?['success'] == true && r.data?['data'] is Map;
      return (ok: ok, message: ok ? (r.data?['message']?.toString()) : 'تعذّر الآن — حاول بعد قليل');
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الآن — حاول بعد قليل'));
    }
  }

  static Future<({bool ok, String? message})> save({bool? enabled, bool? notifyUp, String? companyKey}) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/agent-alerts/settings', data: {
        if (enabled != null) 'enabled': enabled,
        if (notifyUp != null) 'notify_up': notifyUp,
      }, options: _via(companyKey));
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// حال «القراءات الحسّاسة» — آخر قراءةٍ لهذه الشركة: هل يُرفع ما يقرؤه التطبيق ([VitalsReporter]) وتُعاد القراءة كلّ ١٠ د
  static AgentVitalsStatus? vitalsCached;

  /// [companyKey] (شركةٌ أخرى بـ«كل الشركات») ⇒ حالها وحدها — لا يمسّ [vitalsCached] (حال المفتوحة).
  static Future<AgentVitalsStatus?> vitalsStatus({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/agent-alerts/vitals', options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) {
        final st = AgentVitalsStatus.fromJson(Map<String, dynamic>.from(d));
        if ((companyKey ?? CompanyRoute.currentKey) == null) vitalsCached = st;
        return st;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 403 || e.response?.statusCode == 404) {
        if ((companyKey ?? CompanyRoute.currentKey) == null) vitalsCached = AgentVitalsStatus.off;
        return AgentVitalsStatus.off;
      }
      if (kDebugMode) debugPrint('⚠️ agent-vitals status: ${e.message}');
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ agent-vitals status: $e');
    }
    return null;
  }

  static Future<({bool ok, String? message})> saveVitals(AgentVitalSettings s, {String? companyKey}) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/agent-alerts/vitals/settings', data: s.toJson(), options: _via(companyKey));
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// درجةٌ للحدود (هادئ · متوسّط · حسّاس) — الحدود الستّة معاً، والتشغيل والكهرباء كما هما.
  static Future<({bool ok, String? message})> saveVitalsPreset(String preset, {String? companyKey}) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/agent-alerts/vitals/settings', data: {'preset': preset}, options: _via(companyKey));
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// الأجهزة بأهمّيّتها وحالها — null: تعذّر (أو خادمٌ أقدم بلا المسار).
  static Future<({List<AgentAlertDeviceLevel> items, bool canEdit})?> devices({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/agent-alerts/devices', options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) {
        final items = d['items'];
        return (
          items: items is List ? items.map(AgentAlertDeviceLevel.fromJson).whereType<AgentAlertDeviceLevel>().toList() : <AgentAlertDeviceLevel>[],
          canEdit: d['can_edit'] == true,
        );
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ agent-alerts devices: $e');
    }
    return null;
  }

  /// {id ⇒ important|normal|mute|default} — default يعيد ما يناسب نوعه.
  static Future<({bool ok, String? message})> setLevels(Map<int, String> levels, {String? companyKey}) async {
    if (levels.isEmpty) return (ok: true, message: null);
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/agent-alerts/levels', data: {
        'levels': {for (final e in levels.entries) '${e.key}': e.value},
      }, options: _via(companyKey));
      return (ok: r.data?['success'] == true, message: r.data?['message']?.toString());
    } catch (e) {
      return (ok: false, message: _msg(e, 'تعذّر الحفظ'));
    }
  }

  /// قراءاتٌ ⇒ هل ما زال الخادم يريدها (active)؛ null = تعذّر (يُعاد لاحقاً).
  static Future<bool?> uploadVitals(List<Map<String, dynamic>> readings, {String? companyKey}) async {
    if (readings.isEmpty) return true;
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/agent-alerts/vitals', data: {'readings': readings}, options: _via(companyKey));
      final d = r.data?['data'];
      return d is Map ? d['active'] == true : false;
    } on DioException catch (e) {
      if (e.response?.statusCode == 403 || e.response?.statusCode == 404) return false;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// صفحةٌ من السجلّ («تحميل المزيد» — ٩ نوفمبر، المالك: «تنبيهات المشتركين والأجهزة — خلّي بيها ١٠ قراءات وتحميل المزيد»): [size]
  /// الأحدث قبل السطر [before] (رقم آخر ما عُرض — الخادم يقبله منذ ٤ نوفمبر)، و+١ لتعرف أنّ بعدها المزيد. null = تعذّر.
  static Future<AlertsPage<AgentAlertEvent>?> logPage({String? before, int size = 10, String? companyKey}) async {
    final rows = await log(limit: size + 1, before: before == null ? null : int.tryParse(before), companyKey: companyKey);
    if (rows == null) return null;
    final page = rows.take(size).toList();
    final more = rows.length > size;
    return AlertsPage(page, hasMore: more, next: more && page.isNotEmpty ? '${page.last.id}' : null);
  }

  /// الأحدث أوّلاً؛ before = أقدم ما عندك (رقم السطر). null = تعذّر.
  static Future<List<AgentAlertEvent>?> log({int limit = 50, int? before, String? companyKey}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/agent-alerts/log', queryParameters: {
        'limit': limit,
        if (before != null) 'before': before,
      }, options: _via(companyKey));
      final d = r.data?['data'];
      if (r.data?['success'] == true && d is Map) {
        final items = d['items'];
        return items is List ? items.map(AgentAlertEvent.fromJson).whereType<AgentAlertEvent>().toList() : const [];
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ agent-alerts log: $e');
    }
    return null;
  }
}
