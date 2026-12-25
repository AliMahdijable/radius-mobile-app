import 'dart:async';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/company_route.dart';
import 'auth_storage.dart';
import '../core/util/bidi.dart';
import '../models/device_health.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تنبيه المشترك» بمشكلة الاتصال — الحدود والكشف وتركيب الرسالة.
///
/// **يدويّةٌ وحدها**: المدير يضغط الزرّ ويرى المعاينة ثمّ يرسل. الوضع
/// المجدول أُلغي (قرار المستخدم ٢٠٢٦-١٠-٠١: «بس يدوي»).
///
/// ── أين يجري الكشف ولماذا ────────────────────────────────────────
/// على الهاتف وحده: هو من يصل أجهزة المشتركين (نانو / ONT) على شبكة
/// المزوّد، وكاش فحصها في `DeviceProbeApi` محلّيّ. الخادم يحفظ حدود
/// كلّ مدير فقط (`/api/v2/connection-alerts/settings`).
///
/// ── ما يُضبط وما لا يُضبط ─────────────────────────────────────────
/// الإشارة وCCQ والضوئي والحرارة يضبطها المدير ضمن حدودٍ دنيا وعليا.
/// أمّا الكيبل فثابت: «10 ميكا أو غير مربوط» عطلٌ فعليّ، وكلاهما يصل
/// المشترك **سبباً واحداً** لأنّ النتيجة واحدة — نتٌّ غير مستقرّ.
/// (قرار المستخدم ٢٠٢٦-١٠-٠١.)

/// المسموح لكلّ حدّ — مطابقٌ `CONNECTION_ALERT_LIMITS` في server.js.
///
/// ⚠️ الحدود حمايةٌ لا تجميل: حدٌّ متهوّر (إشارة -40) يجعل كلّ المشتركين
/// «مشكلة»، فيصير الشريط على كلّ كارت ويفقد معناه.
class ConnectionAlertLimits {
  ConnectionAlertLimits._();
  static const signalMin = -85, signalMax = -55;
  static const ccqMin = 20, ccqMax = 90;
  static const rxMin = -32.0, rxMax = -20.0;
  static const tempMin = 50, tempMax = 90;
}

class ConnectionAlertThresholds {
  const ConnectionAlertThresholds({
    this.enabled = false,
    this.signalDbm = -60,
    this.ccqPct = 50,
    this.fiberRxDbm = -27,
    this.fiberTempC = 70,
    this.nameMode = 'name',
    this.isDefault = true,
  });

  /// {subscriber_name} بالرسالة (٥–٦ نوفمبر — المالك: «متغير اختيار يخلي اسم المشترك بالعربي او يوزره» ثمّ «ضيف زر اخير الاثنان معا»):
  /// `name` | `username` | `both`.
  final String nameMode;

  /// الميزة **متوقّفة حتّى يفعّلها المدير** (قرار المستخدم ٢٠٢٦-١٠-٠١):
  /// بدونه لا شريط في القائمة ولا زرّ في الكارت.
  final bool enabled;

  /// أضعف من هذا = مشكلة (‎-65 أضعف من ‎-60).
  final int signalDbm;

  /// هذا أو أقلّ = مشكلة.
  final int ccqPct;

  /// أضعف من هذا = مشكلة.
  final double fiberRxDbm;

  /// أعلى من هذا = مشكلة.
  final int fiberTempC;

  /// لم يحفظ المدير حدوداً بعد — هذه الافتراضيّات.
  final bool isDefault;

  static const defaults = ConnectionAlertThresholds();

  factory ConnectionAlertThresholds.fromJson(Map<String, dynamic> j) {
    int i(String k, int fb) {
      final v = j[k];
      if (v is num) return v.round();
      return num.tryParse('$v')?.round() ?? fb;
    }

    double d(String k, double fb) {
      final v = j[k];
      if (v is num) return v.toDouble();
      return double.tryParse('$v') ?? fb;
    }

    final en = j['enabled'];
    return ConnectionAlertThresholds(
      enabled: en == true || en == 1 || en == '1',
      signalDbm: i('signal_dbm', defaults.signalDbm),
      ccqPct: i('ccq_pct', defaults.ccqPct),
      fiberRxDbm: d('fiber_rx_dbm', defaults.fiberRxDbm),
      fiberTempC: i('fiber_temp_c', defaults.fiberTempC),
      nameMode: const ['username', 'both'].contains(j['name_mode']) ? j['name_mode'] as String : 'name',
      isDefault: j['is_default'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'signal_dbm': signalDbm,
        'ccq_pct': ccqPct,
        'fiber_rx_dbm': fiberRxDbm,
        'fiber_temp_c': fiberTempC,
        'name_mode': nameMode,
      };

  ConnectionAlertThresholds copyWith({
    bool? enabled,
    int? signalDbm,
    int? ccqPct,
    double? fiberRxDbm,
    int? fiberTempC,
    String? nameMode,
  }) =>
      ConnectionAlertThresholds(
        enabled: enabled ?? this.enabled,
        signalDbm: signalDbm ?? this.signalDbm,
        ccqPct: ccqPct ?? this.ccqPct,
        fiberRxDbm: fiberRxDbm ?? this.fiberRxDbm,
        fiberTempC: fiberTempC ?? this.fiberTempC,
        nameMode: nameMode ?? this.nameMode,
        isDefault: false,
      );

  /// قيمة {subscriber_name}: الاسم أو اليوزر بحسب [nameMode] — وما غاب أحدهما ⇒ الآخر.
  String subscriberName({String? name, String? username}) {
    final n = (name ?? '').trim();
    final u = (username ?? '').trim();
    if (nameMode == 'username') return u.isNotEmpty ? u : n;
    // «الاثنين معاً» (٦ نوفمبر): «الاسم (اليوزر)» — أحدهما غائب أو مطابقٌ للآخر ⇒ واحد
    if (nameMode == 'both') {
      if (n.isNotEmpty && u.isNotEmpty && n.toLowerCase() != u.toLowerCase()) return '$n ($u)';
      return n.isNotEmpty ? n : u;
    }
    return n.isNotEmpty ? n : u;
  }
}

/// حدود المدير الحاليّ — مخزَّنةٌ في الذاكرة ومربوطةٌ بصاحبها.
///
/// [current] يبدأ بالافتراضيّات كي يعمل شريط القائمة فوراً، ثمّ يُستبدل
/// حين تصل حدود المدير فتُعاد رسم البطاقات وحدها.
class ConnectionAlertSettings {
  ConnectionAlertSettings._();

  static final ValueNotifier<ConnectionAlertThresholds> current =
      ValueNotifier<ConnectionAlertThresholds>(
          ConnectionAlertThresholds.defaults);

  static const _ttl = Duration(minutes: 10);
  static DateTime? _loadedAt;

  /// ⚠️ الكاش مختومٌ بصاحبه: هاتفٌ واحد قد يدخله مديران، وحدود الأوّل
  /// لا يجوز أن تحكم مشتركي الثاني.
  static String? _loadedFor;
  static Future<ConnectionAlertThresholds>? _inFlight;

  static Future<ConnectionAlertThresholds> ensureLoaded({bool force = false}) {
    return _inFlight ??= _load(force).whenComplete(() => _inFlight = null);
  }

  static Future<ConnectionAlertThresholds> _load(bool force) async {
    final adminId = await AuthStorage.readAdminId();
    final fresh = !force &&
        _loadedAt != null &&
        _loadedFor == adminId &&
        DateTime.now().difference(_loadedAt!) < _ttl;
    if (fresh) return current.value;
    if (_loadedFor != adminId) {
      current.value = ConnectionAlertThresholds.defaults;
    }
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
          '/api/v2/connection-alerts/settings');
      final data = r.data?['data'];
      if (r.data?['success'] == true && data is Map) {
        current.value =
            ConnectionAlertThresholds.fromJson(Map<String, dynamic>.from(data));
        _loadedAt = DateTime.now();
        _loadedFor = adminId;
      }
    } catch (e) {
      // فشل الجلب لا يُسقط الميزة: تبقى آخر حدودٍ معروفة أو الافتراضيّات.
      if (!kReleaseMode) debugPrint('🔴 connection-alerts/settings: $e');
    }
    return current.value;
  }

  // ── «كل الشركات» (٢١ نوفمبر): حدود شركة الصفّ ───────────────────────
  //
  // المالك: «ابدي حبي الي تنصحه يبقى ع شركه بقي» — «تنبيه المشترك» لمشترك شركةٍ أخرى يُكشف ويُفعَّل ويُكتب بحدود **شركته**
  // (قراءةٌ موجَّهة لها: companyRoutingAllow network-subscriber-thresholds)، لا حدود المفتوحة ([current]).

  /// يتغيّر كلّما وصلت حدود شركةٍ — شريط القائمة وبلاطة الصفحة يُرسمان معه.
  static final ValueNotifier<int> companyTick = ValueNotifier<int>(0);
  static final Map<String, ({ConnectionAlertThresholds? t, DateTime at})> _byCompany = {};
  static final Map<String, Future<ConnectionAlertThresholds?>> _companyInFlight = {};

  /// التعذّر يُعاد بعد دقيقتين لا مع كلّ رسم.
  static const _companyRetry = Duration(minutes: 2);

  /// المعروف الآن لشركة [key] (null = لم تُقرأ بعد أو تعذّرت) — للرسم، بلا طلب.
  static ConnectionAlertThresholds? peekCompany(String key) => _byCompany[key]?.t;

  /// حدود صفٍّ للرسم (شريط القائمة وبلاطة الصفحة): بلا مفتاح ⇒ [current] كما كان؛ وبمفتاح شركة ⇒ حدودها إن وصلت، وإلّا تُطلب
  /// (مرّةً — [loadCompany]) ويُعاد الرسم مع [companyTick]، وnull حتى تصل (لا شريط بحدود شركةٍ أخرى).
  static ConnectionAlertThresholds? forRow(String? key) {
    if (key == null) return current.value;
    final t = peekCompany(key);
    if (t == null) unawaited(loadCompany(key));
    return t;
  }

  /// حدود شركة [key] — من المخبأ إن كانت طازجة (١٠ د)، وإلّا قراءةٌ موجَّهة واحدة (طلبٌ جارٍ واحد لكلّ شركة). null = تعذّرت
  /// (لا حدود شركةٍ أخرى بدلها). مفتاحٌ غير صالح ⇒ null بلا طلب (لا يذهب للمفتوحة).
  static Future<ConnectionAlertThresholds?> loadCompany(String key, {bool force = false}) {
    if (!CompanyRoute.keyRe.hasMatch(key)) return Future.value(null);
    final e = _byCompany[key];
    if (!force && e != null && DateTime.now().difference(e.at) < (e.t == null ? _companyRetry : _ttl)) {
      return Future.value(e.t);
    }
    final running = _companyInFlight[key];
    if (running != null) return running;
    final f = _fetchCompany(key);
    _companyInFlight[key] = f;
    f.whenComplete(() {
      _companyInFlight.remove(key);
    });
    return f;
  }

  static int _companyGen = 0;

  static Future<ConnectionAlertThresholds?> _fetchCompany(String key) async {
    final gen = _companyGen;
    ConnectionAlertThresholds? t;
    try {
      final r = await CompanyRoute.run(
          key, () => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/connection-alerts/settings'));
      final data = r.data?['data'];
      if (r.data?['success'] == true && data is Map) {
        t = ConnectionAlertThresholds.fromJson(Map<String, dynamic>.from(data));
      }
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 connection-alerts/settings [$key]: $e');
    }
    // جلسةٌ تبدّلت أثناء الطلب ⇒ لا يُحفظ لمن بعدها.
    if (gen != _companyGen) return null;
    // التعذّر يُبقي آخر حدودٍ معروفة لهذه الشركة نفسها (كـ[current]) — لا حدود غيرها.
    final out = t ?? _byCompany[key]?.t;
    _byCompany[key] = (t: out, at: DateTime.now());
    companyTick.value++;
    return out;
  }

  /// مع الجلسة: لا يرث أحدٌ حدود شركات سابقه.
  static void resetCompanies() {
    _companyGen++;
    _byCompany.clear();
    _companyInFlight.clear();
  }

  static Future<({bool ok, String? message})> save(
      ConnectionAlertThresholds t) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/v2/connection-alerts/settings',
        data: t.toJson(),
      );
      final body = r.data ?? const {};
      if (body['success'] == true && body['data'] is Map) {
        current.value = ConnectionAlertThresholds.fromJson(
            Map<String, dynamic>.from(body['data'] as Map));
        _loadedAt = DateTime.now();
        _loadedFor = await AuthStorage.readAdminId();
        return (ok: true, message: body['message']?.toString());
      }
      return (ok: false, message: body['message']?.toString());
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = data is Map ? data['message']?.toString() : null;
      return (ok: false, message: msg ?? 'conn_alerts.save_thresholds_failed'.tr());
    } catch (_) {
      return (ok: false, message: 'conn_alerts.save_thresholds_failed'.tr());
    }
  }
}

// فولتيّة موديول الضوء ليست مشكلةً تُرسل (٦ نوفمبر — المالك: «اريد فولتيه الجهاز الي مشغلته وليس الضوئي»): الـ٣٫٣ V فولتيّة
// الموديول داخل الجهاز، والأدابتر (١٢ V) لا يقيسه جهاز الفايبر ولا النانو. تبقى معروضةً بكارت الجهاز باسمها.
enum ConnectionProblemKind { cable, signal, ccq, fiberRx, fiberTemp }

/// مشكلةٌ مكتشفة في آخر فحص لجهاز المشترك.
class ConnectionProblem {
  const ConnectionProblem({
    required this.kind,
    required this.label,
    required this.vars,
  });

  final ConnectionProblemKind kind;

  /// ما يراه المدير بلغة الواجهة: «LAN غير مربوط» · «Signal -68 dBm».
  /// القيم معزولة الاتّجاه كي لا تنقلب ‎-68 إلى 68- داخل النصّ العربيّ.
  final String label;

  /// متغيّرات سطر هذه المشكلة في القالب ({signal} …).
  ///
  /// ⚠️ **عربيّةٌ دائماً** وإن كانت الواجهة إنجليزيّة: تدخل رسالةً تذهب
  /// للمشترك لا للمدير، كبقيّة رسائل الواتساب (قاعدة التدويل في
  /// المشروع).
  final Map<String, String> vars;

  String get templateType => ConnectionAlertTemplates.lineType(kind);
}

class ConnectionAlerts {
  ConnectionAlerts._();

  /// المشاكل في لقطةٍ واحدة بحسب حدود المدير. فارغة = لا مشكلة.
  ///
  /// ⚠️ «لم نقرأ» ليست «مشكلة»: قيمةٌ غائبة أو غير مفهومة تُتجاوز. فتنبيه
  /// مشتركٍ على قراءةٍ فاشلة يرسله إلى السطح والجهاز سليم.
  static List<ConnectionProblem> detect(
      DeviceHealthSnapshot snap, ConnectionAlertThresholds t) {
    final out = <ConnectionProblem>[];
    if (snap.kind == DeviceKind.ubiquiti && snap.ubnt != null) {
      final u = snap.ubnt!;
      final lan = lanState(u);
      if (lan != null) {
        out.add(ConnectionProblem(
          kind: ConnectionProblemKind.cable,
          label: lan == lanUnplugged
              ? 'conn_alerts.p_lan_unplugged'.tr()
              : 'conn_alerts.p_lan_10'.tr(),
          vars: {'{lan_state}': lan},
        ));
      }
      // صفرٌ ليس قراءة: جهازٌ نصله لا تكون إشارته 0 ولا جودة ربطه 0٪.
      final s = u.signalDbm;
      if (s != null && s < 0 && s < t.signalDbm) {
        final v = iso('$s dBm');
        out.add(ConnectionProblem(
          kind: ConnectionProblemKind.signal,
          label: 'conn_alerts.p_signal'.tr(args: [v]),
          vars: {'{signal}': v},
        ));
      }
      final c = u.ccqPercent;
      if (c != null && c > 0 && c <= t.ccqPct) {
        final v = iso('$c%');
        out.add(ConnectionProblem(
          kind: ConnectionProblemKind.ccq,
          label: 'conn_alerts.p_ccq'.tr(args: [v]),
          vars: {'{ccq}': v},
        ));
      }
    } else if (snap.kind == DeviceKind.ont && snap.ont != null) {
      final o = snap.ont!;
      final rx = double.tryParse(o.rxPower.trim());
      if (rx != null && rx < 0 && rx < t.fiberRxDbm) {
        final v = iso('${_num(rx)} dBm');
        out.add(ConnectionProblem(
          kind: ConnectionProblemKind.fiberRx,
          label: 'conn_alerts.p_fiber_rx'.tr(args: [v]),
          vars: {'{rx_power}': v},
        ));
      }
      final temp = double.tryParse(o.temperature.trim());
      if (temp != null && temp > t.fiberTempC) {
        final v = iso('${_num(temp)}°C');
        out.add(ConnectionProblem(
          kind: ConnectionProblemKind.fiberTemp,
          label: 'conn_alerts.p_fiber_temp'.tr(args: [v]),
          vars: {'{temperature}': v},
        ));
      }
    }
    return out;
  }

  /// قيمتا `{lan_state}` — عربيّتان لأنّهما في رسالة المشترك.
  static String get lanUnplugged => tl('غير مربوط');
  static String get lan10 => tl('يقرأ 10 ميغا');

  /// حالة كيبل LAN إن كانت عطلاً: [lanUnplugged] أو [lan10].
  /// `null` = سليم أو مجهول. (يقرؤها أيضاً رافع القراءات للإرسال التلقائيّ.)
  static String? lanState(UbiquitiStatus u) {
    // لا منافذ مقروءة = لم نعرف، لا «غير مربوط».
    if (u.lanPorts.isEmpty) return null;
    final p = u.primaryLan;
    if (p == null) return null;
    if (!p.plugged) return lanUnplugged;
    // موصولٌ والسرعة مجهولة (airOS 5) ليس عطلاً.
    if (p.speedUnknown) return null;
    final m = RegExp(r'^(\d+)Mbps').firstMatch(p.speed ?? '');
    final mbps = m == null ? null : int.tryParse(m.group(1)!);
    // `0Mbps` يعرضه التطبيق «Unplugged» — والكارت والرسالة يتّفقان.
    if (mbps == 0) return lanUnplugged;
    if (mbps == 10) return lan10;
    return null;
  }

  /// يركّب الرسالة: سطرٌ لكلّ مشكلة داخل {problems} في الرسالة العامّة.
  /// متغيّرات المشترك ({subscriber_name} …) تُملأ بعدها في
  /// `WhatsAppApi.renderForSubscriber`.
  ///
  /// [lines] نصوص المدير لكلّ سطر؛ الناقص منها يأخذ الافتراضيّ.
  static String compose({
    required String envelope,
    required Map<String, String> lines,
    required List<ConnectionProblem> problems,
  }) {
    final rendered = problems
        .map((p) {
          final own = lines[p.templateType]?.trim() ?? '';
          var line = own.isNotEmpty
              ? own
              : ConnectionAlertTemplates.defaultFor(p.templateType);
          p.vars.forEach((k, v) => line = line.replaceAll(k, v));
          return line.trim();
        })
        .where((l) => l.isNotEmpty)
        .join('\n');
    // مديرٌ حذف {problems} من قالبه: لا تُبتلع المشاكل صامتةً.
    if (!envelope.contains('{problems}')) {
      return '${envelope.trimRight()}\n\n$rendered';
    }
    return envelope.replaceAll('{problems}', rendered);
  }

  static String _num(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
}

/// أنواع القوالب ونصوصها الافتراضيّة — **المصدر الوحيد** لها.
///
/// الخادم لا يحمل نسخةً: الرسالة تُركَّب على الهاتف دائماً، وكانت
/// نسخته للوضع المجدول الذي أُلغي.
class ConnectionAlertTemplates {
  ConnectionAlertTemplates._();

  static const envelopeType = 'connection_alert';

  static const lineTypes = <String>[
    'conn_alert_cable',
    'conn_alert_signal',
    'conn_alert_ccq',
    'conn_alert_fiber_rx',
    'conn_alert_fiber_temp',
  ];

  static const allTypes = <String>[envelopeType, ...lineTypes];

  static bool isConnectionType(String type) => allTypes.contains(type);

  static String lineType(ConnectionProblemKind k) => switch (k) {
        ConnectionProblemKind.cable => 'conn_alert_cable',
        ConnectionProblemKind.signal => 'conn_alert_signal',
        ConnectionProblemKind.ccq => 'conn_alert_ccq',
        ConnectionProblemKind.fiberRx => 'conn_alert_fiber_rx',
        ConnectionProblemKind.fiberTemp => 'conn_alert_fiber_temp',
      };

  static Map<String, String> get labels => _labelsTl.value;
  static final _labelsTl = TlMemo(() => <String, String>{
    'connection_alert': tl('تنبيه مشكلة الاتصال'),
    'conn_alert_cable': tl('سطر: خلل الكيبل'),
    'conn_alert_signal': tl('سطر: إشارة ضعيفة'),
    'conn_alert_ccq': tl('سطر: جودة ربط منخفضة'),
    'conn_alert_fiber_rx': tl('سطر: إشارة ضوئيّة ضعيفة'),
    'conn_alert_fiber_temp': tl('سطر: حرارة جهاز الفايبر'),
  });

  /// المتغيّر الخاصّ بكلّ سطر — يُعرض للمدير تحت حقله.
  static const lineVariable = <String, String>{
    'conn_alert_cable': '{lan_state}',
    'conn_alert_signal': '{signal}',
    'conn_alert_ccq': '{ccq}',
    'conn_alert_fiber_rx': '{rx_power}',
    'conn_alert_fiber_temp': '{temperature}',
  };

  static String defaultFor(String type) => _defaults[type] ?? '';

  static Map<String, String> get _defaults => _defaultsTl.value;
  static final _defaultsTl = TlMemo(() => <String, String>{
    'connection_alert': '''
مرحباً {subscriber_name} 👋

لاحظنا مشكلة في اتصال الإنترنت عندك:
{problems}

إذا احتجت إلى مساعدة فتواصل معنا 🙏''',
    'conn_alert_cable':
        tl('• يوجد خلل بكيبل الإنترنت، يرجى التأكّد من ربط الكيبل وسلامته وأنّ الراوتر يعمل.'),
    'conn_alert_signal': tl('• الإشارة ضعيفة ({signal})، يرجى إعادة توجيه الجهاز.'),
    'conn_alert_ccq':
        tl('• جودة الربط منخفضة (CCQ {ccq})، يرجى إعادة توجيه الجهاز.'),
    'conn_alert_fiber_rx':
        tl('• الإشارة الضوئيّة ضعيفة ({rx_power})، يرجى التأكّد من كيبل الفايبر وعدم ثنيه أو كسره.'),
    'conn_alert_fiber_temp':
        tl('• حرارة جهاز الفايبر مرتفعة ({temperature})، يرجى وضعه بمكان مهوّى بعيداً عن الحرارة.'),
  });
}
