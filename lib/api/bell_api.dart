import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import 'api_client.dart';

/// حالة الجرس على الخادم لهذا المستخدم في الصفحة المفتوحة (٦ ديسمبر ٢٠٢٦ — server/bellState.js): آخر «تعليم الكلّ كمقروء»
/// وآخر «مسح الكلّ» بساعة الخادم (مللي ثانية، ٠ = لم يحدث قطّ)، و`now` ساعته وقت الردّ — منها يُحسب فرق ساعة الجهاز.
@immutable
class BellServerState {
  const BellServerState({required this.readAt, required this.clearedAt, required this.serverNow, required this.at});

  final int readAt;
  final int clearedAt;
  final int serverNow;

  /// ساعة الجهاز لحظة وصول الردّ.
  final DateTime at;

  /// وقت الخادم ⇒ ساعة الجهاز (بفرق الساعتين لحظة الردّ). null للصفر (لم يحدث).
  DateTime? toLocal(int serverMs) =>
      serverMs <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(serverMs + at.millisecondsSinceEpoch - serverNow);

  DateTime? get readLocal => toLocal(readAt);
  DateTime? get clearedLocal => toLocal(clearedAt);

  static int _ms(Object? v) {
    if (v is num) return v.floor();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  /// null لردٍّ ليس حالة جرس (خادمٌ أقدم، خطأ).
  static BellServerState? fromJson(Map<String, dynamic>? d, {DateTime? at}) {
    if (d == null || d['success'] != true) return null;
    final now = _ms(d['now']);
    if (now <= 0) return null;
    return BellServerState(
      readAt: _ms(d['read_at']),
      clearedAt: _ms(d['cleared_at']),
      serverNow: now,
      at: at ?? DateTime.now(),
    );
  }
}

/// نداءات الجرس الثلاثة (GET /api/v2/bell?items=0 · POST /api/v2/bell/read · POST /api/v2/bell/clear). null = تعذّر.
class BellApi {
  BellApi._();

  /// للاختبارات: يحلّ محلّ الشبكة.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String method, String path, Map<String, dynamic> params)? debugTransport;

  static Future<Map<String, dynamic>?> _call(String method, String path, Map<String, dynamic> params) async {
    final t = debugTransport;
    if (t != null) return t(method, path, params);
    final r = method == 'GET'
        ? await ApiClient.dio.get<Map<String, dynamic>>(path, queryParameters: params)
        : await ApiClient.dio.post<Map<String, dynamic>>(path, data: params);
    return r.statusCode == 200 ? r.data : null;
  }

  static Future<bool> _signedIn() async {
    if (debugTransport != null) return true;
    try {
      final token = await AuthStorage.readToken();
      return token != null && token.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// الحالة وحدها (بلا السجلّ) لصفحة [adminId].
  /// [adminId] null («كل الشركات» — شركةٌ غير المفتوحة بمفتاحها، ٢٦ ديسمبر): بلا هدف — الخادم يأخذ صفحة الجلسة الموجَّهة نفسها،
  /// كما يسأل جرس الموقع المدموج حرفاً (لا معرّفٌ يُرسل فيُرفض إن اختلفت صيغته).
  static Future<BellServerState?> state(String? adminId) async {
    if (!await _signedIn()) return null;
    try {
      final d = await _call('GET', '/api/v2/bell', {if (adminId != null) 'adminId': adminId, 'items': '0'});
      return BellServerState.fromJson(d);
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ bell state: $e');
      return null;
    }
  }

  /// «تعليم الكلّ كمقروء» (`read`) أو «مسح الكلّ» (`clear`) ⇒ الحالة الجديدة.
  /// [adminId] null: كـ[state] — لشركةٍ بمفتاحها.
  static Future<BellServerState?> mark(String? adminId, String kind) async {
    assert(kind == 'read' || kind == 'clear');
    if (!await _signedIn()) return null;
    try {
      final d = await _call('POST', '/api/v2/bell/$kind', {if (adminId != null) 'adminId': adminId});
      return BellServerState.fromJson(d);
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ bell $kind: $e');
      return null;
    }
  }
}
