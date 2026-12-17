import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/account_api.dart';
import 'account_service.dart';
import 'permissions_service.dart';

/// «احسب كلفة الباقات» (١٨ ديسمبر ٢٠٢٦ — المالك على مقترح «وكلاء يريدون الصافي بلا طرح سعر الباقات»: «تمام بلش اي ضمنه وي ٢٢٠»).
///
/// أساس «الصافي» لصاحب الحساب في التقرير الماليّ وتقرير توزيع الباقات:
/// * بعد كلفة الباقات (الافتراضيّ — كما كان): المبيعات − المصاريف − كلفة الباقات.
/// * النقديّ: المال المستلم − المصاريف (القاعدة النقديّة نفسها التي يراها الموظّف وسوبرنت — [FinanceKPIs.netCash]).
///
/// الاختيار لحسابه بالخادم (`/api/account/report-prefs`) فيطابق الموقع، ونسخةٌ محلّيّة لكلّ حساب تُقرأ أوّلاً فلا يُرسم الرقم
/// الآخر ثمّ يتبدّل. الموظّف لا يرى الكلفة أصلاً ⇒ لا يُسأل الخادم له ويبقى الافتراضيّ.
class ReportNetBasis {
  ReportNetBasis._();

  /// `true` = النقديّ (بلا طرح كلفة الباقات).
  static final ValueNotifier<bool> cash = ValueNotifier<bool>(false);

  static const _kPrefix = 'reports.net_basis.v1.';

  /// منفذا الاختبار: الحساب الحاليّ، وهل الجلسة لموظّف.
  @visibleForTesting
  static String? Function() uidSource = () => AccountService.currentUser?.uid;
  @visibleForTesting
  static bool Function() isEmployee = () => PermissionsService.isEmployee;

  static String? _uid; // الحساب الذي قُرئ له الاختيار
  static bool _serverRead = false;
  static Future<void>? _loading;
  static int _gen = 0; // يُبطل قراءةً متأخّرة بعد reset أو حفظٍ جديد

  /// يقرأ الاختيار (النسخة المحلّيّة فوراً ثمّ الخادم مرّةً بالجلسة). آمنٌ للتكرار.
  static Future<void> ensure() {
    if (isEmployee()) return Future.value();
    final uid = uidSource();
    if (uid == null || uid.isEmpty) return Future.value();
    if (uid == _uid && (_serverRead || _loading != null)) return _loading ?? Future.value();
    if (uid != _uid) {
      _uid = uid;
      _serverRead = false;
    }
    final gen = ++_gen;
    final f = _load(uid, gen);
    _loading = f;
    return f;
  }

  static Future<void> _load(String uid, int gen) async {
    try {
      try {
        final p = await SharedPreferences.getInstance();
        final v = p.getString('$_kPrefix$uid');
        if (gen == _gen && v != null) cash.value = v == 'cash';
      } catch (_) {/* بلا نسخةٍ محلّيّة ⇒ الافتراضيّ حتى يجيب الخادم */}
      try {
        final v = await AccountApi.reportCashBasis();
        if (gen != _gen) return;
        cash.value = v;
        _serverRead = true;
        await _saveLocal(uid, v);
      } catch (_) {
        // تعذّر الخادم ⇒ تبقى النسخة المحلّيّة (أو الافتراضيّ) ويُعاد السؤال بفتحٍ لاحق
      }
    } finally {
      if (gen == _gen) _loading = null;
    }
  }

  static Future<void> _saveLocal(String uid, bool v) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('$_kPrefix$uid', v ? 'cash' : 'cost');
    } catch (_) {}
  }

  /// يغيّر الاختيار: يُعرض فوراً، ويُرجع لما كان إن رفضه الخادم أو تعذّر (`false` ⇒ يُقال للمستخدم).
  static Future<bool> set(bool v) async {
    final uid = uidSource();
    if (uid == null || uid.isEmpty || isEmployee()) return false;
    final old = cash.value;
    final gen = ++_gen; // قراءةٌ جارية لا تكتب فوق اختيارٍ أحدث
    _loading = null;
    cash.value = v;
    try {
      final saved = await AccountApi.setReportCashBasis(v);
      if (gen == _gen) {
        cash.value = saved;
        _uid = uid;
        _serverRead = true;
      }
      await _saveLocal(uid, saved);
      return saved == v;
    } catch (_) {
      if (gen == _gen) cash.value = old;
      return false;
    }
  }

  /// خروجٌ أو تبديل حساب: لا يرث الحساب التالي اختيار السابق.
  static void reset() {
    _gen++;
    _uid = null;
    _serverRead = false;
    _loading = null;
    cash.value = false;
  }
}
