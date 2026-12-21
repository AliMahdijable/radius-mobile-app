import 'package:flutter/foundation.dart';

import '../models/merged_company.dart';
import '../models/subscriber.dart';
import '../services/merged_mode.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «حالة تطبيق المشترك» للوكيل (١٠ ديسمبر ٢٠٢٦ — المالك على سطر التبليغات «4 من اللي عدهم التطبيق إشعارات هاتفهم متوقّفة»: «هاي
/// الميزه مهمه نكدر نضيفه بمكان حتى الوكيل يعرف يامشترك مفعل شعارات بالتطبيق ووضعه تمام»). عقد server/appStatus.js (6f940f98):
///
///   GET /api/v2/portal/app-status → {success, enabled, fresh_days, summary:{on,off,old,total,android,iphone},
///        subscribers:[{co, idx, s: on|off|old, seen (ms), android, iphone, label}]}
///
/// لكلّ مشتركٍ من مشتركي الوكيل عنده تطبيق MyServices (أجهزةٌ طازجة ٦٠ يوماً) — بحساب التبليغات نفسه. من لا يرد ⇒ «بلا تطبيق».
/// لقطةٌ واحدة مشتركة ([AppStatusStore]) تقرؤها صفحة المشترك والقائمة والتبليغات وبوّابة المشترك — دقيقةٌ قبل إعادة الطلب.

enum AppState { on, off, old, none }

class AppStatusEntry {
  const AppStatusEntry({required this.idx, required this.state, this.seen, this.android = 0, this.iphone = 0, this.label});
  final String idx;
  final AppState state;
  final DateTime? seen;
  final int android;
  final int iphone;

  /// يوزر المشترك كما حفظه تطبيقه.
  final String? label;

  static AppStatusEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final idx = raw['idx']?.toString().trim() ?? '';
    final s = raw['s'];
    final state = s == 'on' ? AppState.on : s == 'off' ? AppState.off : s == 'old' ? AppState.old : null;
    if (idx.isEmpty || state == null) return null;
    final seen = raw['seen'];
    final label = raw['label'];
    return AppStatusEntry(
      idx: idx,
      state: state,
      seen: seen is num && seen > 0 ? DateTime.fromMillisecondsSinceEpoch(seen.toInt()) : null,
      android: raw['android'] is int ? raw['android'] as int : 0,
      iphone: raw['iphone'] is int ? raw['iphone'] as int : 0,
      label: label is String && label.trim().isNotEmpty ? label.trim() : null,
    );
  }
}

class AppStatusSnapshot {
  const AppStatusSnapshot({this.enabled = false, this.on = 0, this.off = 0, this.old = 0, this.total = 0, this.entries = const {}});
  final bool enabled;
  final int on;
  final int off;
  final int old;
  final int total;
  final Map<String, AppStatusEntry> entries;

  static const disabled = AppStatusSnapshot();

  AppState stateOf(String? idx) => idx == null ? AppState.none : (entries[idx.trim()]?.state ?? AppState.none);

  List<AppStatusEntry> listOf(AppState s) => [for (final e in entries.values) if (e.state == s) e];

  static AppStatusSnapshot fromJson(Map<String, dynamic>? b) {
    if (b == null || b['success'] != true || b['enabled'] != true) return disabled;
    final sum = b['summary'] is Map ? b['summary'] as Map : const {};
    int n(Object? v) => v is int ? v : 0;
    final entries = <String, AppStatusEntry>{};
    if (b['subscribers'] is List) {
      for (final x in b['subscribers'] as List) {
        if (AppStatusEntry.fromJson(x) case final e?) entries[e.idx] = e;
      }
    }
    return AppStatusSnapshot(
        enabled: true, on: n(sum['on']), off: n(sum['off']), old: n(sum['old']), total: n(sum['total']), entries: entries);
  }
}

class AppStatusStore {
  AppStatusStore._();

  static const path = '/api/v2/portal/app-status';
  static final ValueNotifier<AppStatusSnapshot> current = ValueNotifier(AppStatusSnapshot.disabled);
  static DateTime? _at;
  static Future<void>? _flight;

  /// يجلب اللقطة (أو يكتفي بما عمره < دقيقة). تعذّرٌ يُبقي ما قبله.
  static Future<void> load({bool force = false}) {
    final at = _at;
    if (!force && at != null && DateTime.now().difference(at) < const Duration(minutes: 1)) return Future.value();
    return _flight ??= _fetch().whenComplete(() => _flight = null);
  }

  static Future<void> _fetch() async {
    final gen = _gen;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path);
      if (gen != _gen) return;
      if (r.statusCode == 200 && r.data?['success'] == true) {
        current.value = AppStatusSnapshot.fromJson(r.data);
        _at = DateTime.now();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[AppStatusStore] $e');
    }
  }

  // ─── «كل الشركات» (١١ ديسمبر — الدفعة هـ): لقطةٌ لكلّ شركةٍ بمفتاحها ───
  // صفّ شركةٍ في الوضع يحمل مفتاحها، ورقمه (idx) يتكرّر بين الشركات ⇒ حاله من لقطة **شركته** بطلبٍ موجَّه، لا من لقطة المفتوحة.
  static final Map<String, ({DateTime at, AppStatusSnapshot snap})> _companies = {};
  static final Map<String, Future<void>> _companyFlight = {};
  static int _gen = 0;

  /// يتغيّر حين تصل (أو تتعذّر) لقطة شركة — يسمعه رمز صفحة المشترك.
  static final ValueNotifier<int> companyTick = ValueNotifier<int>(0);

  /// هل يوجّه الخادم القراءة لهذه الشركة؟ (companyRoutingAllow portal-app-status: الساس وايرث لنك والمُضافة — لا المشروع الوطنيّ
  /// القديم ولا فايبر اكس)، ومفتاحٌ ليس مفتاح شركةٍ معروفة لا يُسأل به شيء.
  static bool servedCompany(String? key) {
    if (key == null || !CompanyRoute.keyRe.hasMatch(key)) return false;
    final c = MergedMode.companyOf(key);
    return c != null && c.provider != MergedProvider.ftth && c.provider != MergedProvider.fiberx;
  }

  /// لقطة شركة [key] المحفوظة — null: لم تُقرأ بعد أو لا تُسأل.
  static AppStatusSnapshot? ofCompany(String? key) => key == null ? null : _companies[key]?.snap;

  /// لقطة صفّ [s] (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل… ضيفوها وعمموها»): بمفتاح شركته ⇒ لقطة شركته
  /// (null: لم تُقرأ أو لا تُسأل)؛ بلا مفتاح ⇒ المفتوحة. رمز القائمة وفلترها بها — كانا للمفتوحة وحدها.
  static AppStatusSnapshot? snapFor(Subscriber s) => s.companyKey == null ? current.value : ofCompany(s.companyKey);

  /// حال صفّ [s] من لقطته — none بلا لقطةٍ مفعّلة.
  static AppState stateFor(Subscriber s) {
    final sn = snapFor(s);
    return sn == null || !sn.enabled ? AppState.none : sn.stateOf(s.idx);
  }

  /// لصفّ [s] لقطةٌ مفعّلة (فلتر القائمة يعدّه؛ صفّ شركةٍ لم تُقرأ أو لا تُفعِّل الميزة يبقى خارجه — لا «بلا تطبيق» كاذبة).
  static bool knownFor(Subscriber s) => snapFor(s)?.enabled ?? false;

  /// «كل الشركات»: لقطات كلّ شركةٍ ظهرت صفوفها (كلٌّ بمدّته).
  static Future<void> loadCompanies(Iterable<String> keys, {bool force = false}) =>
      Future.wait<void>([for (final k in keys.toSet()) loadCompany(k, force: force)]);

  /// يجلب لقطة شركة [key] بطلبٍ موجَّه بمفتاحها (أو يكتفي بما عمره < دقيقة — والتعذّر كذلك: لا إلحاح على خادمٍ يرفض).
  static Future<void> loadCompany(String? key, {bool force = false}) {
    if (key == null || !servedCompany(key)) return Future.value();
    final hit = _companies[key];
    if (!force && hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 1)) return Future.value();
    return _companyFlight[key] ??= _fetchCompany(key);
  }

  static Future<void> _fetchCompany(String key) async {
    final gen = _gen;
    AppStatusSnapshot? snap;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path, options: CompanyRoute.explicit(key));
      if (r.statusCode == 200 && r.data?['success'] == true) snap = AppStatusSnapshot.fromJson(r.data);
    } catch (e) {
      if (kDebugMode) debugPrint('[AppStatusStore] $key: $e');
    } finally {
      if (gen == _gen) {
        // كتلةٌ لا سهم: remove يعيد المستقبل نفسه
        _companyFlight.remove(key);
        // تعذّرٌ يُبقي ما قبله (أو «غير مفعّل» فلا رمز) — ووقته يُحفظ فلا يُعاد الطلب قبل دقيقة
        _companies[key] = (at: DateTime.now(), snap: snap ?? _companies[key]?.snap ?? AppStatusSnapshot.disabled);
        companyTick.value++;
      }
    }
  }

  /// جلسةٌ جديدة (خروج/تبديل شركة): لا يرث أحدٌ لقطة سابقه — رقم المشترك نفسه في شركةٍ أخرى مشتركٌ آخر.
  static void reset() {
    _gen++;
    current.value = AppStatusSnapshot.disabled;
    _at = null;
    _flight = null;
    _companies.clear();
    _companyFlight.clear();
  }

  @visibleForTesting
  static void debugReset() => reset();
}
