import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import 'api_client.dart';

/// «إعدادات الإرسال» (١٥ ديسمبر — المالك: «نخلي الشيء اختياري للوكيل وننطيه تنبيهات وتحذيرات … احنا نخلي السقف الآمن»، ثمّ
/// «لاتخلي هو يوافق» و«نعم تدخل بالتطبيق»؛ الخادم server/waSendPrefs.js). لرسائل الأرقام الجديدة (من لم يراسل الوكيل قبل):
///   GET  /api/whatsapp/send-settings/:adminId                ⇒ [WaSendSettings]
///   POST /api/whatsapp/send-settings/:adminId/preview {…}    ⇒ [WaSendSettings] لمسودّةٍ بلا حفظ (المؤشّر الحيّ)
///   PUT  /api/whatsapp/send-settings/:adminId {…}|{mode:auto} ⇒ [WaSendSettings] (صلاحيّة whatsapp.connect)
/// السقف فوق الآمن ⇒ 409 SEND_CAP_ABOVE_SAFE دائماً (لا موافقة تفتحه).
///
/// «تحكّمٌ كامل» (١٦ ديسمبر — المالك: «وين عدد الدفعات وين تقسيم الدفعات بالوقت وين بين كل رساله ورساله … مو المفروض تحكم كامل»):
/// [mealsPerDay] عدد الدفعات باليوم (موزّعةٌ بالتساوي)، [mealHours] ساعاتٌ يختارها (تغلب العدد)، [gapColdS]/[gapWarmS] الفاصل بالثواني
/// للأرقام الجديدة وللقديمة. خادمٌ أقدم لا يعرفها ⇒ [WaSendSettings.fullControl] false والورقة كما كانت.
class WaSendPrefs {
  const WaSendPrefs({
    this.cap,
    this.gap = 'normal',
    this.meal,
    this.startHour,
    this.stopHour,
    this.mealsPerDay,
    this.mealHours,
    this.gapColdS,
    this.gapWarmS,
  });

  /// null = تلقائيّ.
  final int? cap;

  /// calm · normal · fast.
  final String gap;
  final int? meal;
  final int? startHour;
  final int? stopHour;
  final int? mealsPerDay;
  final List<int>? mealHours;
  final int? gapColdS;
  final int? gapWarmS;

  static const gaps = ['calm', 'normal', 'fast'];

  bool get isAuto =>
      cap == null &&
      gap == 'normal' &&
      meal == null &&
      startHour == null &&
      stopHour == null &&
      mealsPerDay == null &&
      (mealHours == null || mealHours!.isEmpty) &&
      gapColdS == null &&
      gapWarmS == null;

  /// [full]: الخادم يعرف الحقول الجديدة — تُرسل كلّها (null = تلقائيّ)؛ وإلّا الخمسة وحدها كما كانت (الخادم الأقدم لا يعرفها).
  Map<String, dynamic> toJson({bool full = false}) => {
        'cap': cap,
        'gap': gap,
        'meal': meal,
        'start_hour': startHour,
        'stop_hour': stopHour,
        if (full) ...{
          'meals_per_day': mealsPerDay,
          'meal_hours': mealHours == null || mealHours!.isEmpty ? null : mealHours,
          'gap_cold_s': gapColdS,
          'gap_warm_s': gapWarmS,
        },
      };

  WaSendPrefs copyWith({int? cap, String? gap, int? meal, int? startHour, int? stopHour}) => WaSendPrefs(
        cap: cap ?? this.cap,
        gap: gap ?? this.gap,
        meal: meal ?? this.meal,
        startHour: startHour ?? this.startHour,
        stopHour: stopHour ?? this.stopHour,
      );

  static WaSendPrefs fromJson(Object? d) {
    final m = d is Map ? d : const {};
    final g = m['gap']?.toString();
    final hours = m['meal_hours'];
    return WaSendPrefs(
      cap: _int(m['cap']),
      gap: gaps.contains(g) ? g! : 'normal',
      meal: _int(m['meal']),
      startHour: _int(m['start_hour']),
      stopHour: _int(m['stop_hour']),
      mealsPerDay: _int(m['meals_per_day']),
      mealHours: hours is List
          ? [
              for (final h in hours)
                if (_int(h) != null) _int(h)!
            ]
          : null,
      gapColdS: _int(m['gap_cold_s']),
      gapWarmS: _int(m['gap_warm_s']),
    );
  }
}

int? _int(Object? v) => v == null ? null : (v is num ? v.toInt() : int.tryParse(v.toString()));
int _intOr(Object? v, int d) => _int(v) ?? d;
(int, int) _pair(Object? v, (int, int) d) => v is List && v.length == 2 ? (_intOr(v[0], d.$1), _intOr(v[1], d.$2)) : d;

/// «وضع المخاطرة» (١٨ ديسمبر — المالك: «أنت على مسؤوليتك تفتح قد ما تريد، تسقف رسائل للمشتركين»): مدير الصفحة يكتب حدّه اليوميّ
/// للأرقام الجديدة فوق الحدّ الآمن بموافقةٍ صريحة على نصّ الخطر ([warning])، ويطفئه متى شاء. إشارات واتساب نفسه توقف الرفع.
/// [available] = مفتاح المالك مفتوحٌ لهذه الصفحة وليست مشارِكة. خادمٌ أقدم ⇒ لا حقل ⇒ [WaSendSettings.riskMode] null.
class WaRiskMode {
  const WaRiskMode({
    required this.available,
    required this.on,
    this.cap,
    required this.min,
    required this.max,
    this.ackAt,
    required this.warning,
  });

  final bool available;
  final bool on;
  final int? cap;
  final int min;
  final int max;
  final DateTime? ackAt;
  final String warning;

  static WaRiskMode? fromJson(Object? d) {
    if (d is! Map) return null;
    final min = _intOr(d['min'], 10);
    return WaRiskMode(
      available: d['available'] == true,
      on: d['on'] == true,
      cap: _int(d['cap']),
      min: min,
      max: _intOr(d['max'], 1000),
      ackAt: d['ack_at'] == null ? null : DateTime.tryParse(d['ack_at'].toString())?.toLocal(),
      warning: d['warning']?.toString() ?? '',
    );
  }
}

class WaSendSettings {
  const WaSendSettings({
    required this.smart,
    required this.custom,
    required this.prefs,
    required this.autoCap,
    required this.autoMeal,
    required this.autoStart,
    required this.autoStop,
    required this.effCap,
    required this.effMeal,
    required this.effMealsPerDay,
    required this.effStart,
    required this.effStop,
    required this.effGapSeconds,
    required this.safeCap,
    required this.why,
    required this.used,
    required this.left,
    required this.brakeUntil,
    required this.cap,
    required this.meal,
    required this.start,
    required this.stop,
    required this.gapSeconds,
    required this.riskLevel,
    required this.riskReasons,
    this.fullControl = false,
    this.mealsPerDayRange = (1, 12),
    this.gapColdRange = (20, 300),
    this.gapWarmRange = (7, 300),
    this.batchMax = 40,
    this.effBatchMode = 'hourly',
    this.effBatchSize = 0,
    this.effBatchTimes = const [],
    this.effWarmSeconds = (20, 40),
    this.sharedFrom,
    this.riskMode,
    this.numberPages = 1,
  });

  /// «الحدّ للرقم» و«واتساب واحد» (١٨ ديسمبر): صفحات هذا الرقم — أكثر من واحدة ⇒ «أُرسل اليوم» والحدّ يُعدّان للرقم كلّه.
  final int numberPages;

  /// «واتساب واحد لكلّ صفحاتك» (١٨ ديسمبر): الصفحة ترسل من واتساب صفحةٍ أخرى (معرّفها) ⇒ هذه إعدادات ذلك الرقم، للقراءة هنا.
  final String? sharedFrom;
  bool get shared => (sharedFrom ?? '').isNotEmpty;

  /// «وضع المخاطرة» — null بخادمٍ أقدم.
  final WaRiskMode? riskMode;

  /// «تحكّمٌ كامل» (١٦ ديسمبر): الخادم يعرف الدفعات والثواني (bounds.meals_per_day وgap_cold_s).
  final bool fullControl;
  final (int, int) mealsPerDayRange;
  final (int, int) gapColdRange;
  final (int, int) gapWarmRange;
  final int batchMax;

  /// hourly (دفعةٌ بالساعة) · batches (دفعاتٌ بأوقاتها).
  final String effBatchMode;
  final int effBatchSize;

  /// أوقات الدفعات «HH:MM» ببغداد (فارغة بالدفعة بالساعة).
  final List<String> effBatchTimes;
  final (int, int) effWarmSeconds;

  /// «الإرسال الذكي» مفعّلٌ لهذا الحساب (وإلّا لا معنى للإعدادات ⇒ لا بطاقة).
  final bool smart;
  final bool custom;
  final WaSendPrefs prefs;
  final int autoCap;
  final int autoMeal;
  final int autoStart;
  final int autoStop;
  final int effCap;
  final int effMeal;
  final int effMealsPerDay;
  final int effStart;
  final int effStop;
  final (int, int) effGapSeconds;

  /// حدّ اليوم الآمن (السلّم/الرفع)، وسببه: ladder · lift · cool · brake · base · clean · agent.
  final int safeCap;
  final String why;
  final int used;
  final int left;
  final DateTime? brakeUntil;

  /// حدود الاختيار من الخادم.
  final (int, int) cap;
  final (int, int) meal;
  final (int, int) start;
  final (int, int) stop;

  /// الفاصل بالثواني لكلّ اختيار (calm/normal/fast).
  final Map<String, (int, int)> gapSeconds;

  /// green · yellow · red.
  final String riskLevel;
  final List<String> riskReasons;

  bool get braked => brakeUntil != null;

  static WaSendSettings? fromJson(Object? d) {
    if (d is! Map) return null;
    final auto = d['auto'] is Map ? d['auto'] as Map : const {};
    final eff = d['effective'] is Map ? d['effective'] as Map : const {};
    final today = d['today'] is Map ? d['today'] as Map : const {};
    final b = d['bounds'] is Map ? d['bounds'] as Map : const {};
    final risk = d['risk'] is Map ? d['risk'] as Map : const {};
    final gaps = <String, (int, int)>{
      for (final g in (b['gaps'] is List ? b['gaps'] as List : const []))
        if (g is Map && WaSendPrefs.gaps.contains(g['key']?.toString())) g['key'].toString(): _pair(g['seconds'], (30, 60)),
    };
    final safe = _intOr(today['safe_cap'], 30);
    final level = risk['level']?.toString();
    return WaSendSettings(
      smart: d['smart'] == true,
      custom: d['mode'] == 'custom',
      prefs: WaSendPrefs.fromJson(d['prefs']),
      autoCap: _intOr(auto['cap'], safe),
      autoMeal: _intOr(auto['meal'], 15),
      autoStart: _intOr(auto['start_hour'], 9),
      autoStop: _intOr(auto['stop_hour'], 21),
      effCap: _intOr(eff['cap'], safe),
      effMeal: _intOr(eff['meal'], 15),
      effMealsPerDay: _intOr(eff['meals_per_day'], 1),
      effStart: _intOr(eff['start_hour'], 9),
      effStop: _intOr(eff['stop_hour'], 21),
      effGapSeconds: _pair(eff['gap_seconds'], (30, 60)),
      safeCap: safe,
      why: today['why']?.toString() ?? 'base',
      used: _intOr(today['used'], 0),
      left: _intOr(today['left'], 0),
      brakeUntil: today['brake_until'] == null ? null : DateTime.tryParse(today['brake_until'].toString())?.toLocal(),
      cap: _pair(b['cap'], (10, safe)),
      meal: _pair(b['meal'], (5, 30)),
      start: _pair(b['start_hour'], (7, 12)),
      stop: _pair(b['stop_hour'], (17, 23)),
      gapSeconds: gaps.isEmpty ? const {'calm': (60, 120), 'normal': (30, 60), 'fast': (20, 40)} : gaps,
      riskLevel: const ['green', 'yellow', 'red'].contains(level) ? level! : 'green',
      riskReasons: [for (final r in (risk['reasons'] is List ? risk['reasons'] as List : const [])) r.toString()],
      fullControl: b['meals_per_day'] is List && b['gap_cold_s'] is List,
      mealsPerDayRange: _pair(b['meals_per_day'], (1, 12)),
      gapColdRange: _pair(b['gap_cold_s'], (20, 300)),
      gapWarmRange: _pair(b['gap_warm_s'], (7, 300)),
      batchMax: _intOr(b['batch_max'], 40),
      effBatchMode: eff['batch_mode'] == 'batches' ? 'batches' : 'hourly',
      effBatchSize: _intOr(eff['batch_size'], _intOr(eff['meal'], 15)),
      effBatchTimes: [for (final t in (eff['batch_times'] is List ? eff['batch_times'] as List : const [])) t.toString()],
      effWarmSeconds: _pair(eff['warm_seconds'], (20, 40)),
      sharedFrom: (d['shared_from']?.toString() ?? '').isEmpty ? null : d['shared_from'].toString(),
      riskMode: WaRiskMode.fromJson(d['risk_mode']),
      numberPages: _intOr(today['number_pages'], 1).clamp(1, 1000),
    );
  }
}

typedef WaSendResult = ({WaSendSettings? data, String? error, String? code, int? safeCap});

class WaSendSettingsApi {
  WaSendSettingsApi._();

  static Future<String?> _path() async {
    final id = await AuthStorage.readAdminId();
    return id == null ? null : '/api/whatsapp/send-settings/$id'; // كقوالب الواتساب (المعرّف بلا ترميز)
  }

  /// null ⇒ خادمٌ أقدم أو بلا صلاحيّة أو تعذّر — لا تُعرض البطاقة.
  static Future<WaSendSettings?> load() async {
    final p = await _path();
    if (p == null) return null;
    try {
      final r = await ApiClient.dio.get<dynamic>(p);
      final b = r.data;
      return b is Map && b['success'] == true ? WaSendSettings.fromJson(b['data']) : null;
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 send-settings GET: $e');
      return null;
    }
  }

  /// المؤشّر والقيم الفعليّة لمسودّة — بلا حفظ. [full]: الخادم يعرف الدفعات والثواني ([WaSendSettings.fullControl]).
  static Future<WaSendResult> preview(WaSendPrefs p, {bool full = false}) =>
      _send('POST', '/preview', p.isAuto ? {'mode': 'auto'} : p.toJson(full: full));

  /// يحفظ ([prefs] null أو تلقائيّ ⇒ {mode:auto}). بخادمٍ أقدم ([full] false) تُرسل الخمسة وحدها — والأحدث يُبقي ما لم يُرسَل.
  static Future<WaSendResult> save(WaSendPrefs? prefs, {bool full = false}) =>
      _send('PUT', '', prefs == null || prefs.isAuto ? {'mode': 'auto'} : prefs.toJson(full: full));

  /// «وضع المخاطرة»: [cap] ⇒ تشغيلٌ بحدٍّ وموافقة؛ null ⇒ إطفاء. مدير الصفحة وحده (الخادم يردّ الموظّف 403 RISK_OWNER_ONLY).
  static Future<WaSendResult> setRisk({int? cap}) async {
    final p = await _path();
    if (p == null) return (data: null, error: 'انتهت الجلسة — سجّل الدخول', code: null, safeCap: null);
    try {
      final r = await ApiClient.dio.put<dynamic>('$p/risk', data: cap == null ? {'on': false} : {'on': true, 'cap': cap, 'ack': true});
      final b = r.data;
      if (b is Map && b['success'] == true) return (data: WaSendSettings.fromJson(b['data']), error: null, code: null, safeCap: null);
      return (data: null, error: (b is Map ? b['message']?.toString() : null) ?? 'تعذّر حفظ وضع المخاطرة', code: null, safeCap: null);
    } on DioException catch (e) {
      final b = e.response?.data;
      final status = e.response?.statusCode;
      final msg = b is Map ? b['message']?.toString() : null;
      final code = b is Map ? b['code']?.toString() : null;
      final known = status == 400 || status == 403 || status == 409;
      return (
        data: null,
        error: known && msg != null
            ? msg
            : status == 403
                ? 'لا صلاحيّة لتغيير وضع المخاطرة'
                : 'تعذّر حفظ وضع المخاطرة — أعد المحاولة',
        code: code,
        safeCap: null,
      );
    } catch (_) {
      return (data: null, error: 'تعذّر حفظ وضع المخاطرة — أعد المحاولة', code: null, safeCap: null);
    }
  }

  static Future<WaSendResult> _send(String method, String suffix, Map<String, dynamic> body) async {
    final p = await _path();
    if (p == null) return (data: null, error: 'انتهت الجلسة — سجّل الدخول', code: null, safeCap: null);
    try {
      final r = await ApiClient.dio.request<dynamic>('$p$suffix', data: body, options: Options(method: method));
      final b = r.data;
      if (b is Map && b['success'] == true) return (data: WaSendSettings.fromJson(b['data']), error: null, code: null, safeCap: null);
      return (data: null, error: (b is Map ? b['message']?.toString() : null) ?? 'تعذّر الحفظ', code: null, safeCap: null);
    } on DioException catch (e) {
      final b = e.response?.data;
      final status = e.response?.statusCode;
      final msg = b is Map ? b['message']?.toString() : null;
      final code = b is Map ? b['code']?.toString() : null;
      if (status == 403) return (data: null, error: 'لا صلاحيّة لتعديل إعدادات الإرسال', code: 'NO_PERMISSION', safeCap: null);
      return (
        data: null,
        error: (status == 400 || status == 409) && msg != null ? msg : 'تعذّر حفظ إعدادات الإرسال — أعد المحاولة',
        code: code,
        safeCap: b is Map ? _int(b['safe_cap']) : null,
      );
    } catch (_) {
      return (data: null, error: 'تعذّر حفظ إعدادات الإرسال — أعد المحاولة', code: null, safeCap: null);
    }
  }
}
