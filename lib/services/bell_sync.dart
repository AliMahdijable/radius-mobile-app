import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/bell_api.dart';
import '../api/company_route.dart';
import 'alerts_service.dart';
import 'auth_storage.dart';
import 'inbox_service.dart';

/// 🔔 «تعليم الكلّ كمقروء» و«مسح الكلّ» متزامنان بين التطبيق والموقع وأجهزة المستخدم (٦ ديسمبر ٢٠٢٦ — المالك: «اضافة زر مسح
/// جميع الاشعارات وتعليم كمقروء في التطبيق والويب»). الحالة على الخادم لكلّ (صفحة، مستخدم) — المالك وكلّ موظّفٍ وحده
/// (server/bellState.js): وقت آخر «قراءة الكلّ» ووقت آخر «مسح الكلّ». هنا يُحوَّلان لساعة الجهاز بفرقها عن ساعة الخادم وقت الردّ، ثمّ:
///   • الصندوق المحلّيّ ([InboxService.applyCutoffs]): ما وصل قبل وقت المسح يُحذف، وقبل وقت القراءة يُعلَّم مقروءاً — لإشعارات
///     الصفحة المفتوحة (وما بلا وسم صفحة).
///   • تنبيهات المشتركين (قربوا الانتهاء + انتهوا اليوم): الجرس يعدّ ما دخل القائمتين بعد وقت القراءة وحده ([AlertsService.fresh])؛
///     القائمتان نفسهما تبقيان ظاهرتين كما هما.
///   • طلبات التجديد والتذاكر لا تُمسّ — تبقى معدودةً حتى تُعالَج (قراراه ٤ و٩ نوفمبر).
/// الضغطة تنفَّذ على الجهاز فوراً ثمّ تُرسل؛ وإن تعذّر الإرسال تُعاد مع المزامنة التالية (لا تضيع).
class BellSync {
  BellSync._();

  /// لا يُسأل الخادم أكثر من مرّةٍ في هذه المدّة إلّا بطلب (فتح الجرس، العودة للتطبيق).
  static const Duration ttl = Duration(seconds: 30);
  static const String _prefsPrefix = 'bell_sync_v1:';

  static String? _adminId;
  static DateTime? _read;
  static DateTime? _cleared;
  static DateTime? _syncedAt;
  static Future<void>? _inflight;
  static int _epoch = 0;

  /// ضغطةٌ لم يأخذها الخادم بعد ('read' | 'clear') — تُرسل مع المزامنة التالية.
  static String? _pending;

  /// للاختبارات: الصفحة المفتوحة بلا AuthStorage.
  @visibleForTesting
  static Future<String?> Function()? debugAdminId;

  /// وقت «قراءة الكلّ» بساعة الجهاز للصفحة المفتوحة (null = لم يقرأ قطّ).
  static DateTime? get readCutoff => _read;
  static DateTime? get clearedCutoff => _cleared;
  @visibleForTesting
  static String? get pending => _pending;

  static Future<String?> _openAdminId() async {
    try {
      final f = debugAdminId;
      final id = f != null ? await f() : await AuthStorage.readAdminId();
      final t = id?.trim() ?? '';
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  static DateTime? _later(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return b.isAfter(a) ? b : a;
  }

  /// يقرأ الخادم (بمهلة [ttl] إلّا بـ[force]) ويطبّق الوقتين. لا يرمي.
  static Future<void> sync({bool force = false}) {
    final running = _inflight;
    if (running != null) return running;
    final at = _syncedAt;
    if (!force && at != null && DateTime.now().difference(at) < ttl) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _sync(epoch)).catchError((Object e) {
      if (kDebugMode) debugPrint('⚠️ BellSync: $e');
    }).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _sync(int epoch) async {
    final adminId = await _ensureAdmin(epoch);
    if (adminId == null || epoch != _epoch) return;
    final p = _pending;
    if (p != null) {
      // ضغطةٌ لم تصل: تُرسل أوّلاً (ردّها الحالة الجديدة كاملةً)
      final s = await BellApi.mark(adminId, p);
      if (epoch != _epoch) return;
      if (s != null) {
        if (_pending == p) _pending = null;
        _syncedAt = DateTime.now();
        await _merge(adminId, s);
      }
      return;
    }
    final s = await BellApi.state(adminId);
    if (s == null || epoch != _epoch) return;
    _syncedAt = DateTime.now();
    await _merge(adminId, s);
  }

  /// الصفحة المفتوحة: أوّل مرّةٍ لها ⇒ آخر حالةٍ محفوظة على الجهاز تُطبَّق فوراً (لا رقم مرتفع لحظة الإقلاع حتى يردّ الخادم).
  static Future<String?> _ensureAdmin(int epoch) async {
    final adminId = await _openAdminId();
    if (adminId == null || epoch != _epoch) return null;
    if (_adminId != adminId) {
      _adminId = adminId;
      _read = null;
      _cleared = null;
      _syncedAt = null;
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('$_prefsPrefix$adminId');
        if (raw != null) {
          final j = jsonDecode(raw);
          if (j is Map) {
            final r = (j['read'] as num?)?.toInt() ?? 0;
            final c = (j['cleared'] as num?)?.toInt() ?? 0;
            if (r > 0) _read = DateTime.fromMillisecondsSinceEpoch(r);
            if (c > 0) _cleared = DateTime.fromMillisecondsSinceEpoch(c);
          }
        }
      } catch (_) {/* لا حالة محفوظة */}
      if (epoch != _epoch) return null;
      await _apply();
    }
    return adminId;
  }

  static Future<void> _merge(String adminId, BellServerState s) async {
    if (adminId != _adminId) return;
    final r = _later(_read, s.readLocal), c = _later(_cleared, s.clearedLocal);
    if (r == _read && c == _cleared) return;
    _read = r;
    _cleared = c;
    await _apply();
    await _save(adminId);
  }

  static Future<void> _apply() async {
    final id = _adminId;
    if (id == null) return;
    await InboxService.applyCutoffs(adminId: id, readBefore: _read, clearBefore: _cleared);
    AlertsService.setSeenCutoff(_read);
  }

  static Future<void> _save(String adminId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_prefsPrefix$adminId',
        jsonEncode({'read': _read?.millisecondsSinceEpoch ?? 0, 'cleared': _cleared?.millisecondsSinceEpoch ?? 0}),
      );
    } catch (_) {/* الحفظ تحسينٌ لا شرط */}
  }

  /// «تعليم الكلّ كمقروء»: الصندوق كلّه مقروءٌ فوراً، وتنبيهات المشتركين الحاليّة لا تُعدّ، ثمّ الخادم.
  /// ⇒ true إن أخذها الخادم (false: تمّت هنا وتُعاد مع المزامنة التالية).
  static Future<bool> markAllRead() => _press('read');

  /// «مسح الكلّ»: الصندوق يُفرَّغ فوراً ويُقرأ الكلّ، ثمّ الخادم (فيُمسح من الموقع والأجهزة الأخرى). ⇒ كـ[markAllRead].
  static Future<bool> clearAll() => _press('clear');

  static Future<bool> _press(String kind) async {
    final epoch = _epoch;
    // بدقّة المللي ثانية — كما يُحفظ على الجهاز ويقرؤه الإقلاع التالي
    final now = DateTime.fromMillisecondsSinceEpoch(DateTime.now().millisecondsSinceEpoch);
    if (kind == 'clear') {
      await InboxService.clear();
    } else {
      await InboxService.markAllRead();
    }
    final adminId = await _ensureAdmin(epoch);
    if (adminId == null || epoch != _epoch) return false;
    _read = _later(_read, now);
    if (kind == 'clear') _cleared = _later(_cleared, now);
    AlertsService.setSeenCutoff(_read);
    await _save(adminId);
    // المسح يشمل القراءة: لا يُستبدل مسحٌ معلَّق بقراءة
    _pending = (_pending == 'clear' || kind == 'clear') ? 'clear' : 'read';
    final sent = _pending!;
    final s = await CompanyRoute.runOpen(() => BellApi.mark(adminId, sent));
    if (epoch != _epoch) return false;
    if (s == null) return false;
    if (_pending == sent) _pending = null;
    _syncedAt = DateTime.now();
    await _merge(adminId, s);
    return true;
  }

  /// الخروج وتبديل الشركة: لا حالة صفحةٍ تعبر لأخرى (والضغطة المعلّقة تسقط معها — تخصّ تلك الجلسة).
  static void reset() {
    _epoch++;
    _adminId = null;
    _read = null;
    _cleared = null;
    _syncedAt = null;
    _pending = null;
    _inflight = null;
  }
}
