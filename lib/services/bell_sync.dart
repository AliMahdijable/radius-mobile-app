import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/bell_api.dart';
import '../api/company_route.dart';
import '../models/merged_company.dart';
import 'alerts_service.dart';
import 'auth_storage.dart';
import 'inbox_service.dart';
import 'merged_mode.dart';

/// 🔔 «تعليم الكلّ كمقروء» و«مسح الكلّ» متزامنان بين التطبيق والموقع وأجهزة المستخدم (٦ ديسمبر ٢٠٢٦ — المالك: «اضافة زر مسح
/// جميع الاشعارات وتعليم كمقروء في التطبيق والويب»). الحالة على الخادم لكلّ (صفحة، مستخدم) — المالك وكلّ موظّفٍ وحده
/// (server/bellState.js): وقت آخر «قراءة الكلّ» ووقت آخر «مسح الكلّ». هنا يُحوَّلان لساعة الجهاز بفرقها عن ساعة الخادم وقت الردّ، ثمّ:
///   • الصندوق المحلّيّ ([InboxService.applyCutoffs]): ما وصل قبل وقت المسح يُحذف، وقبل وقت القراءة يُعلَّم مقروءاً — لإشعارات
///     الصفحة المفتوحة (وما بلا وسم صفحة).
///   • تنبيهات المشتركين (قربوا الانتهاء + انتهوا اليوم): الجرس يعدّ ما دخل القائمتين بعد وقت القراءة وحده ([AlertsService.fresh])؛
///     القائمتان نفسهما تبقيان ظاهرتين كما هما.
///   • طلبات التجديد والتذاكر لا تُمسّ — تبقى معدودةً حتى تُعالَج (قراراه ٤ و٩ نوفمبر).
/// الضغطة تنفَّذ على الجهاز فوراً ثمّ تُرسل؛ وإن تعذّر الإرسال تُعاد مع المزامنة التالية (لا تضيع).
///
/// «كل الشركات» (٢٦ ديسمبر ٢٠٢٦ — المالك: «كلها ب ٢٢٢»؛ كجرس الموقع المدموج): الصندوق على الجهاز يجمع إشعارات كلّ شركاتك
/// («إشعارات كلّ شركاتي»)، وكانت الحالة تُقرأ وتُرسل للمفتوحة وحدها — ضغطةٌ هنا لا تصل بقيّة الشركات (إشعاراتها تبقى غير مقروءة
/// بموقعها وأجهزتها)، وقراءةٌ أو مسحٌ من هناك لا يصل إشعاراتها هنا. في الوضع الآن: حالة كلّ شركةٍ غير المفتوحة تُقرأ بمفتاحها
/// وتُطبَّق على إشعاراتها الموسومة بها وحدها، والضغطة تُرسل لكلٍّ منها (ما تعذّر يُعاد مع المزامنة التالية). الجرس يُوجَّه للساس
/// وايرث لنك والشركات المُضافة (زرّاه كتابة — لا فايبر اكس)؛ وصفحةٌ ليست صفحة الموظّف الحاليّة تُقرأ ولا يُكتب لها (الخادم يرفض).
/// تنبيهات المشتركين ([AlertsService.fresh]) بوقت قراءة المفتوحة كما كانت.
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

  /// «كل الشركات»: ضغطةٌ لم يأخذها خادم شركةٍ غير المفتوحة بعد (معرّف مديرها ⇒ 'read' | 'clear').
  static final Map<String, String> _pendingOthers = {};

  /// للاختبارات: الصفحة المفتوحة بلا AuthStorage.
  @visibleForTesting
  static Future<String?> Function()? debugAdminId;

  /// وقت «قراءة الكلّ» بساعة الجهاز للصفحة المفتوحة (null = لم يقرأ قطّ).
  static DateTime? get readCutoff => _read;
  static DateTime? get clearedCutoff => _cleared;
  @visibleForTesting
  static String? get pending => _pending;
  @visibleForTesting
  static Map<String, String> get pendingOthers => Map.unmodifiable(_pendingOthers);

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
    run = CompanyRoute.runOpen(() => _sync(epoch)).then((_) => _syncOthers(epoch)).catchError((Object e) {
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

  /// من يُوجَّه له الجرس وزرّاه (جدول التوجيه بالخادم: bell · bell-read · bell-clear).
  static bool _routable(MergedCompany c) =>
      c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit;

  /// شركات الوضع غير المفتوحة التي يُوجَّه لها الجرس. خارج الوضع، أو المفتوحة غير معروفة: لا أحد.
  static Future<List<MergedCompany>> _others() async {
    if (!MergedMode.active.value) return const [];
    final open = (await MergedMode.openAdminId())?.trim() ?? '';
    if (open.isEmpty) return const [];
    return [
      for (final c in MergedMode.usable)
        if (c.adminId.trim().isNotEmpty && c.adminId != open && c.adminId != _adminId && _routable(c)) c,
    ];
  }

  /// حالة الشركات غير المفتوحة — شركتان معاً على الأكثر. لا يرمي.
  static Future<void> _syncOthers(int epoch) async {
    try {
      final others = await _others();
      if (epoch != _epoch) return;
      // ضغطةٌ معلّقة لشركةٍ لم تعد بين شركاتك تسقط
      _pendingOthers.removeWhere((id, _) => !others.any((c) => c.adminId == id));
      for (var i = 0; i < others.length; i += 2) {
        await Future.wait([for (final c in others.skip(i).take(2)) _syncOther(c, epoch)]);
        if (epoch != _epoch) return;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ BellSync others: $e');
    }
  }

  /// شركةٌ غير المفتوحة بمفتاحها: ضغطةٌ لم تصلها تُرسل أوّلاً (ردّها الحالة الجديدة)، وإلّا تُقرأ حالتها؛ ثمّ تُطبَّق على إشعاراتها
  /// الموسومة بها وحدها. الطلب بمفتاحها بلا معرّف مدير — الخادم يأخذ صفحة جلستها الموجَّهة (كجرس الموقع المدموج حرفاً).
  static Future<void> _syncOther(MergedCompany c, int epoch) async {
    try {
      final id = c.adminId;
      final p = _pendingOthers[id];
      final send = p != null && MergedOps.writeLockAt(c.key) == null;
      final s = await CompanyRoute.run(c.key, () => send ? BellApi.mark(null, p) : BellApi.state(null));
      if (s == null || epoch != _epoch) return;
      if (send && _pendingOthers[id] == p) _pendingOthers.remove(id);
      await InboxService.applyCutoffs(adminId: id, readBefore: s.readLocal, clearBefore: s.clearedLocal, untagged: false);
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ BellSync ${c.key}: $e');
    }
  }

  /// الضغطة لبقيّة الشركات: تُسجَّل معلّقةً لكلٍّ منها ثمّ تُرسل ([_syncOther]) — ما تعذّر يبقى للمزامنة التالية.
  static Future<void> _pressOthers(String kind, int epoch) async {
    try {
      final others = await _others();
      if (epoch != _epoch) return;
      for (final c in others) {
        // صفحةٌ ليست صفحة الموظّف الحاليّة: كتابتها مرفوضةٌ بالخادم — لا تُعلَّق لها ضغطة
        if (MergedOps.writeLockAt(c.key) != null) continue;
        final was = _pendingOthers[c.adminId];
        // المسح يشمل القراءة: لا يُستبدل مسحٌ معلَّق بقراءة
        _pendingOthers[c.adminId] = (was == 'clear' || kind == 'clear') ? 'clear' : 'read';
      }
      await _syncOthers(epoch);
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ BellSync press others: $e');
    }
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
    // «كل الشركات»: الضغطة لبقيّة شركاتك كذلك — في الخلفيّة (لا تنتظرها الشاشة ولا تتوقّف على ردّ المفتوحة)
    final others = _pressOthers(kind, epoch);
    unawaited(others);
    debugOthers = others;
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

  /// للاختبارات: إرسال آخر ضغطةٍ لبقيّة الشركات (يجري في الخلفيّة).
  @visibleForTesting
  static Future<void>? debugOthers;

  /// الخروج وتبديل الشركة: لا حالة صفحةٍ تعبر لأخرى (والضغطة المعلّقة تسقط معها — تخصّ تلك الجلسة).
  static void reset() {
    _epoch++;
    _adminId = null;
    _read = null;
    _cleared = null;
    _syncedAt = null;
    _pending = null;
    _pendingOthers.clear();
    debugOthers = null;
    _inflight = null;
  }
}
