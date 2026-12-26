import 'package:flutter/foundation.dart';

import '../core/util/error_text.dart';
import 'api_client.dart';

/// «تصميم الرئيسيّة» (١٧ ديسمبر — المالك: «كل وكيل يصمم داشبورد خاص به … وشلون راح تتعامل ويا موظفين الجوا»، ثمّ «تخليه
/// بالاعدادات هو يسويها … ابدي بيه»): تصميمٌ واحد للصفحة على الخادم (`/api/v2/dashboard-design` — server/dashboardDesign.js) يقرؤه
/// التطبيق والموقع: ترتيب أقسام الرئيسيّة وظهورها، حالات المشتركين بترتيبها، شكل الدائرة، نصفا «الرصيد والديون»، وفترة الإيرادات
/// الأولى. وخيار الموظّفين: «مثل رئيسيّتي» · «تصميمٌ خاصٌّ بهم» · «كلّ موظّفٍ يصمّم لنفسه».
///
/// ظهور أقسام الصفحة مصدره «نطاق العرض» على الخادم (admin_hidden_sections) — التصميم يقرؤه ويكتبه، فلا حالتان تختلفان.
/// خادمٌ أقدم بلا المسار ⇒ null فالرئيسيّة كما كانت («نطاق العرض» وحده).
enum DashShape { subRing, connRing, bar, nums }

enum DashPeriod { day, week, month }

enum DashEmpMode { same, custom, own }

@immutable
class DashDesign {
  const DashDesign({
    required this.sections,
    required this.statuses,
    this.shape = DashShape.subRing,
    this.walletBalance = true,
    this.walletDebts = true,
    this.revenuePeriod = DashPeriod.day,
  });

  /// أقسام الرئيسيّة بترتيبها (الهاتف يرسمها به) وظهورها. «حركة المرور» (٢٦ ديسمبر — المالك: «ولاتنسى تضمنها بتصميم الصفحه
  /// الرئيسي») بمكانها منذ ٢٢١: بعد المشتركين.
  static const sectionKeys = ['subscribers', traffic, 'wallet', 'revenue', 'packages', 'activities', 'wa_banner'];

  /// مفتاح قسم «حركة المرور».
  static const traffic = 'traffic';

  /// قسمٌ أُضيف بعد نشر «تصميم الرئيسيّة»: غيابه عن تصميمٍ محفوظٍ قبله (أو عن خادمٍ لا يعرفه بعد) ⇒ مكانه المعتاد لا آخر الصفحة.
  static const _homeAfter = {traffic: 'subscribers'};

  /// حالات بطاقة المشتركين بترتيبها — الستّ الأولى ظاهرةٌ افتراضاً (كما اليوم).
  static const statusKeys = ['active', 'online', 'offline', 'expired', 'near', 'nonet', 'disabled', 'neglected', 'debtors'];
  static const statusDefaultOn = {'active', 'online', 'offline', 'expired', 'near', 'nonet'};

  final List<(String, bool)> sections;
  final List<(String, bool)> statuses;
  final DashShape shape;
  final bool walletBalance;
  final bool walletDebts;
  final DashPeriod revenuePeriod;

  /// الرئيسيّة اليوم: كلّ الأقسام (إلّا ما أخفاه «نطاق العرض»)، الحالات الستّ، حلقة الاشتراك، الرصيد والديون، إيرادات اليوم.
  factory DashDesign.defaults({Set<String> hidden = const {}}) => DashDesign(
        sections: [for (final k in sectionKeys) (k, !hidden.contains(k))],
        statuses: [for (final k in statusKeys) (k, statusDefaultOn.contains(k))],
      );

  static List<(String, bool)> _list(Object? raw, List<String> allowed, bool Function(String) defOn) {
    final out = <(String, bool)>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map) continue;
        final k = e['k'];
        if (k is! String || !allowed.contains(k) || out.any((x) => x.$1 == k)) continue;
        out.add((k, e['on'] == true));
      }
    }
    for (final k in allowed) {
      if (out.any((x) => x.$1 == k)) continue;
      final home = out.indexWhere((x) => x.$1 == _homeAfter[k]);
      out.insert(home < 0 ? out.length : home + 1, (k, defOn(k)));
    }
    return out;
  }

  /// ردّ الخادم ⇒ التصميم بالشكل نفسه الذي يعتمده (مفاتيح معروفة بلا تكرار، والناقص يُلحق بآخره بافتراضه — و«حركة المرور» بمكانها
  /// المعتاد). null = ليس كائناً.
  static DashDesign? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final w = raw['wallet'];
    T pick<T extends Enum>(List<T> values, Object? v, T fallback) =>
        values.where((e) => e.name == v).firstOrNull ?? fallback;
    return DashDesign(
      sections: _list(raw['sections'], sectionKeys, (_) => true),
      statuses: _list(raw['statuses'], statusKeys, statusDefaultOn.contains),
      shape: pick(DashShape.values, raw['shape'], DashShape.subRing),
      walletBalance: w is Map ? w['balance'] != false : true,
      walletDebts: w is Map ? w['debts'] != false : true,
      revenuePeriod: pick(DashPeriod.values, raw['revenuePeriod'], DashPeriod.day),
    );
  }

  Map<String, Object?> toJson() => {
        'v': 1,
        'sections': [for (final s in sections) {'k': s.$1, 'on': s.$2}],
        'statuses': [for (final s in statuses) {'k': s.$1, 'on': s.$2}],
        'shape': shape.name,
        'wallet': {'balance': walletBalance, 'debts': walletDebts},
        'revenuePeriod': revenuePeriod.name,
      };

  bool sectionOn(String k) => sections.firstWhere((e) => e.$1 == k, orElse: () => (k, true)).$2;

  /// التصميم نفسه وقد ظهر القسم [k] أو اختفى — مكانه كما هو.
  DashDesign withSection(String k, bool on) => copyWith(sections: [for (final s in sections) s.$1 == k ? (k, on) : s]);

  /// الحالات الظاهرة بترتيبها.
  List<String> get shownStatuses => [for (final s in statuses) if (s.$2) s.$1];

  DashDesign copyWith({
    List<(String, bool)>? sections,
    List<(String, bool)>? statuses,
    DashShape? shape,
    bool? walletBalance,
    bool? walletDebts,
    DashPeriod? revenuePeriod,
  }) =>
      DashDesign(
        sections: sections ?? this.sections,
        statuses: statuses ?? this.statuses,
        shape: shape ?? this.shape,
        walletBalance: walletBalance ?? this.walletBalance,
        walletDebts: walletDebts ?? this.walletDebts,
        revenuePeriod: revenuePeriod ?? this.revenuePeriod,
      );

  @override
  bool operator ==(Object other) =>
      other is DashDesign &&
      listEquals(other.sections, sections) &&
      listEquals(other.statuses, statuses) &&
      other.shape == shape &&
      other.walletBalance == walletBalance &&
      other.walletDebts == walletDebts &&
      other.revenuePeriod == revenuePeriod;

  @override
  int get hashCode => Object.hash(Object.hashAll(sections), Object.hashAll(statuses), shape, walletBalance, walletDebts, revenuePeriod);
}

/// ما يعرفه الخادم: التصميم الفعّال لمن طلب، ومن يحفظ ماذا.
@immutable
class DashDesignState {
  const DashDesignState({
    required this.isEmployee,
    required this.canEdit,
    required this.mode,
    required this.source,
    required this.design,
    this.employeesMode = DashEmpMode.same,
    this.employeesDesign,
    this.trafficOnServer = false,
  });

  final bool isEmployee;

  /// المدير يحفظ تصميم صفحته دائماً؛ الموظّف حين يسمح له مديره («كلّ موظّفٍ يصمّم لنفسه»).
  final bool canEdit;

  /// للموظّف: خيار مديره.
  final DashEmpMode mode;

  /// page · employees · own · default.
  final String source;
  final DashDesign design;

  /// للمدير: خيار موظّفيه وتصميمهم (null = تصميم الصفحة نفسه).
  final DashEmpMode employeesMode;
  final DashDesign? employeesDesign;

  /// الخادم يحفظ قسم «حركة المرور» (٢٦ ديسمبر). خادمٌ أقدم ⇒ ظهورها على هذا الجهاز وحده ([MainTrafficVisibility]).
  final bool trafficOnServer;

  DashDesignState withDesign(DashDesign d) => DashDesignState(
        isEmployee: isEmployee,
        canEdit: canEdit,
        mode: mode,
        source: source,
        design: d,
        employeesMode: employeesMode,
        employeesDesign: employeesDesign,
        trafficOnServer: trafficOnServer,
      );

  static DashEmpMode _mode(Object? v) => DashEmpMode.values.where((e) => e.name == v).firstOrNull ?? DashEmpMode.same;

  static DashDesignState? fromJson(Object? body) {
    if (body is! Map || body['success'] != true) return null;
    final d = DashDesign.fromJson(body['design']);
    if (d == null) return null;
    final emps = body['employees'];
    final raw = (body['design'] as Map)['sections'];
    return DashDesignState(
      isEmployee: body['role'] == 'employee',
      canEdit: body['canEdit'] == true,
      mode: _mode(body['mode']),
      source: (body['source'] ?? 'default').toString(),
      design: d,
      employeesMode: emps is Map ? _mode(emps['mode']) : DashEmpMode.same,
      employeesDesign: emps is Map ? DashDesign.fromJson(emps['design']) : null,
      trafficOnServer: raw is List && raw.any((e) => e is Map && e['k'] == DashDesign.traffic),
    );
  }
}

typedef DashSaveResult = ({bool ok, String? message, DashDesignState? state});

abstract final class DashboardDesignApi {
  static const path = '/api/v2/dashboard-design';

  /// null = خادمٌ أقدم بلا المسار أو تعذّر — الرئيسيّة كما كانت.
  static Future<DashDesignState?> load() async {
    try {
      final r = await ApiClient.dio.get<Object?>(path);
      return DashDesignState.fromJson(r.data);
    } catch (e) {
      _log('GET', e);
      return null;
    }
  }

  /// تصميم من يطلب (المدير: صفحته؛ الموظّف: لنفسه حين يُسمح له). null = «إرجاع الرئيسيّة كما كانت».
  static Future<DashSaveResult> save(DashDesign? design) => _put(path, {'design': design?.toJson()});

  /// خيار الموظّفين (للمدير). [design] يُرسل مع «تصميمٌ خاصٌّ بهم» وحده.
  static Future<DashSaveResult> saveEmployees(DashEmpMode mode, {DashDesign? design, bool withDesign = false}) =>
      _put('$path/employees', {'mode': mode.name, if (withDesign) 'design': design?.toJson()});

  static Future<DashSaveResult> _put(String p, Map<String, Object?> body) async {
    try {
      final r = await ApiClient.dio.put<Object?>(p, data: body);
      final st = DashDesignState.fromJson(r.data);
      if (st == null) {
        final b = r.data;
        final msg = b is Map && b['message'] is String ? b['message'] as String : 'تعذّر الحفظ';
        return (ok: false, message: msg, state: null);
      }
      return (ok: true, message: null, state: st);
    } catch (e) {
      _log('PUT', e);
      return (ok: false, message: humanError(e, fallback: 'تعذّر الحفظ'), state: null);
    }
  }

  static void _log(String op, Object e) {
    if (kDebugMode) debugPrint('DashboardDesignApi $op: $e');
  }
}

/// التصميم الفعّال لهذه الجلسة — الرئيسيّة ترسم به، وشاشة الإعداد تحدّثه بعد الحفظ.
abstract final class DashDesignStore {
  static final ValueNotifier<DashDesignState?> state = ValueNotifier<DashDesignState?>(null);

  static Future<DashDesignState?> refresh() async {
    final s = await DashboardDesignApi.load();
    if (s != null) state.value = s;
    return s;
  }

  static void set(DashDesignState s) => state.value = s;

  /// الجلسة انتهت أو تبدّلت الشركة.
  static void reset() => state.value = null;
}
