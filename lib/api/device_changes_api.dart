import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/radio_edit.dart';
import 'api_client.dart';

/// سجلّ «تعديلات الأجهزة» بالخادم — منو غيّر، وشنو، ومتى، وكيف انتهى (٢٥ ديسمبر، المرحلة الثالثة).
///
/// التعديل نفسه يذهب من الهاتف للجهاز مباشرةً (الخادم لا يراه) — فالسطر يُكتب **قبل** أن يُلمس الجهاز ([start])، ويُحدَّث بما
/// انتهى إليه ([finish]). لا سطر ⇒ لا تعديل: رفض الخادم (صلاحيّة «تعديل الأجهزة»، أو الميزة موقوفة) وتعذّر الوصول إليه يوقفان
/// العمليّة قبل أيّ أمرٍ على الجهاز.
///
///   POST /api/v2/admin/devices/:id/config-changes        ← {kind, engine, iface, before, after, lines, undo_seconds} ⇒ {data: {id}}
///   PUT  /api/v2/admin/devices/config-changes/:cid       ← {outcome, note?}
///   GET  /api/v2/admin/devices/config-changes?device_id= ⇒ {data: [...]}
///
/// «القدرات» (٢٦ ديسمبر): كلّ عمليّةٍ تحمل `engine` (طريقة الكتابة) — والخادم يفتح «النوع:المحرّك» لما جُرّب حيّاً وحده
/// ([DeviceCaps])؛ رفضه (409 DEVICE_CONFIG_CLOSED) يوقف العمليّة هنا قبل لمس الجهاز كأيّ رفضٍ آخر.
/// ⛔ كلمات السرّ لا تخرج من الهاتف: مفاتيح السرّ تُحذف من `before`/`after` ([withoutSecrets]) وبند السرّ بلا قيمتيه — والخادم
/// يقنّعها مرّةً ثانية لو وصلت.
class DeviceChangesApi {
  DeviceChangesApi._();

  /// كيف انتهى التعديل.
  static const confirmed = 'confirmed'; // ثُبّت
  static const reverted = 'reverted'; // أُرجع يدويّاً
  static const autoReverted = 'auto_reverted'; // رجع الجهاز وحده (انتهت المهلة)
  static const left = 'left'; // أُغلقت الشاشة والتراجع مسلَّح — الجهاز يرجع وحده
  static const failed = 'failed'; // لم يُغيَّر شيء (رفض الجهاز)
  static const lost = 'lost'; // انقطع الاتّصال ولم يُعرف المآل
  static const done = 'done'; // عمليّةٌ تتمّ مرّةً (نسخة احتياطيّة، فصل جلسة، إعادة تشغيل منفذ)

  /// محرّك الكتابة لنوع جهاز الراديو — جزء القدرة بعد النقطتين.
  static String engineOf(RadioEditKind k) => switch (k) {
        RadioEditKind.routerOs => 'routeros',
        RadioEditKind.airOs => 'airos6',
      };

  /// مفتاح جهازٍ يحمل سرّاً (كلمة سرّ الشبكة بأسمائها عند ميكروتك ويوبيكويتي) — لا يُرسل للخادم.
  static final _secretKey = RegExp('psk|pre-shared-key|passphrase|password|passwd|secret|private-key', caseSensitive: false);

  /// الخريطة بلا مفاتيح السرّ.
  @visibleForTesting
  static Map<String, String> withoutSecrets(Map<String, String> m) => {
        for (final e in m.entries)
          if (!_secretKey.hasMatch(e.key)) e.key: e.value,
      };

  @visibleForTesting
  static Future<int> Function(int deviceId, Map<String, dynamic> body) startCall = _start;
  @visibleForTesting
  static Future<void> Function(int id, Map<String, dynamic> body) finishCall = _finish;

  @visibleForTesting
  static Future<List<DeviceChange>> Function({int? deviceId, required int limit}) listCall = _list;

  @visibleForTesting
  static void resetForTest() {
    startCall = _start;
    finishCall = _finish;
    listCall = _list;
  }

  static String _fieldName(RadioField f) => switch (f) {
        RadioField.freq => 'freq',
        RadioField.width => 'width',
        RadioField.txPower => 'tx_power',
        RadioField.ssid => 'ssid',
        RadioField.scanList => 'scan_list',
      };

  /// يفتح سطر السجلّ قبل التعديل ويعيد رقمه. يرمي [DeviceChangeRefused] برسالة الخادم (أو تعذّر الوصول).
  /// [kind] «radio» لتعديل جهازٍ واحد، و«link» لطرفٍ من وصلةٍ تُغيَّر بطرفيها (قدرةٌ أخرى بالخادم).
  static Future<int> start(int deviceId, {required RadioPlan plan, required int undoSeconds, String kind = 'radio'}) => startCall(deviceId, {
        'kind': kind,
        'engine': engineOf(plan.kind),
        'iface': plan.iface,
        'before': withoutSecrets(plan.undo),
        'after': withoutSecrets(plan.set),
        'lines': [
          for (final l in plan.lines) {'what': _fieldName(l.what), 'from': l.from, 'to': l.to},
        ],
        'undo_seconds': undoSeconds,
      });

  /// يفتح سطر السجلّ لعمليّةٍ غير الراديو (نسخة احتياطيّة، منفذ، جلسة…) ويعيد رقمه. [lines] ما يُعرض في السجلّ؛ [undoSeconds] 0 لما
  /// لا يرجع وحده. يرمي [DeviceChangeRefused] برسالة الخادم — وعندها لا يُلمس الجهاز.
  static Future<int> startOp(
    int deviceId, {
    required String kind,
    required String engine,
    required List<({String what, String from, String to})> lines,
    String iface = '',
    Map<String, String> before = const {},
    Map<String, String> after = const {},
    int undoSeconds = 0,
  }) =>
      startCall(deviceId, {
        'kind': kind,
        'engine': engine,
        'iface': iface,
        'before': withoutSecrets(before),
        'after': withoutSecrets(after),
        'lines': [
          for (final l in lines) {'what': l.what, 'from': l.from, 'to': l.to},
        ],
        'undo_seconds': undoSeconds,
      });

  /// يحدّث السطر بمآله. تعذّره لا يُفشل ما تمّ على الجهاز — يعاد مرّةً ثمّ يُترك (الخادم يعدّ السطر المفتوح «لم يُعرف مآله»).
  static Future<void> finish(int id, String outcome, {String? note}) async {
    final body = {'outcome': outcome, if ((note ?? '').isNotEmpty) 'note': note};
    for (var i = 0; i < 2; i++) {
      try {
        await finishCall(id, body);
        return;
      } catch (_) {/* يُعاد مرّة */}
    }
  }

  static DeviceChangeRefused _refused(Object e, String fallback) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['message'] is String && (data['message'] as String).trim().isNotEmpty) {
        return DeviceChangeRefused(data['message'] as String, code: data['code']?.toString());
      }
      if (e.response == null) {
        return DeviceChangeRefused('تعذّر تسجيل العمليّة بالخادم — لا يُعدَّل الجهاز بلا سجلّ. تأكّد من اتّصال الإنترنت ثمّ أعد', code: 'net');
      }
    }
    return DeviceChangeRefused(fallback);
  }

  static Future<int> _start(int deviceId, Map<String, dynamic> body) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/admin/devices/$deviceId/config-changes', data: body);
      final data = r.data?['data'];
      final Object? id = r.data?['success'] == true && data is Map ? data['id'] : null;
      if (id is! num || id <= 0) throw DeviceChangeRefused((r.data?['message'] ?? 'تعذّر تسجيل العمليّة بالخادم').toString());
      return id.toInt();
    } on DeviceChangeRefused {
      rethrow;
    } catch (e) {
      throw _refused(e, 'تعذّر تسجيل العمليّة بالخادم — لم يُغيَّر شيء على الجهاز');
    }
  }

  static Future<void> _finish(int id, Map<String, dynamic> body) async {
    final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/admin/devices/config-changes/$id', data: body);
    if (r.data?['success'] != true) throw Exception(r.data?['message'] ?? 'تعذّر تحديث السجلّ');
  }

  /// آخر التعديلات (لجهازٍ أو للكلّ)، الأحدث أوّلاً.
  static Future<List<DeviceChange>> list({int? deviceId, int limit = 50}) => listCall(deviceId: deviceId, limit: limit);

  static Future<List<DeviceChange>> _list({int? deviceId, required int limit}) async {
    final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/admin/devices/config-changes',
        queryParameters: {if (deviceId != null) 'device_id': deviceId, 'limit': limit});
    if (r.data?['success'] != true || r.data?['data'] is! List) throw Exception(r.data?['message'] ?? 'تعذّر جلب سجلّ التعديلات');
    return [
      for (final row in r.data!['data'] as List)
        if (row is Map) DeviceChange.fromJson(Map<String, dynamic>.from(row)),
    ];
  }
}

/// الخادم رفض فتح سطر السجلّ (صلاحيّة، ميزةٌ موقوفة، جهازٌ ليس للحساب) أو تعذّر الوصول إليه — برسالةٍ تُعرض كما هي.
class DeviceChangeRefused implements Exception {
  DeviceChangeRefused(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

/// سطرٌ من سجلّ التعديلات.
@immutable
class DeviceChange {
  const DeviceChange({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    required this.iface,
    this.kind = 'radio',
    required this.lines,
    required this.outcome,
    required this.actor,
    required this.byEmployee,
    required this.at,
    this.finishedAt,
    this.note,
  });

  final int id;
  final int deviceId;
  final String deviceName;
  final String iface;

  /// نوع العمليّة كما سجّله الخادم (radio · backup · port · ppp · onu …).
  final String kind;

  /// «ماذا»: الحقل ومن وإلى.
  final List<({String what, String from, String to})> lines;

  /// [DeviceChangesApi.confirmed]… · «unknown» (سطرٌ مفتوح فات وقته — يحسبه الخادم) · أو فارغ = ما زال قيد التجربة.
  final String outcome;
  final String actor;
  final bool byEmployee;
  final DateTime? at;
  final DateTime? finishedAt;

  /// ما قاله الجهاز حين رفض، أو سبب عدم معرفة المآل — إن سُجّل.
  final String? note;

  factory DeviceChange.fromJson(Map<String, dynamic> j) {
    DateTime? t(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
    return DeviceChange(
      id: (j['id'] as num?)?.toInt() ?? 0,
      deviceId: (j['device_id'] as num?)?.toInt() ?? 0,
      deviceName: (j['device_name'] ?? '').toString(),
      iface: (j['iface'] ?? '').toString(),
      kind: (j['kind'] ?? '').toString().isEmpty ? 'radio' : j['kind'].toString(),
      lines: [
        for (final l in (j['lines'] is List ? j['lines'] as List : const []))
          if (l is Map) (what: (l['what'] ?? '').toString(), from: (l['from'] ?? '').toString(), to: (l['to'] ?? '').toString()),
      ],
      outcome: (j['outcome'] ?? '').toString(),
      actor: (j['actor_name'] ?? '').toString(),
      byEmployee: j['actor_is_employee'] == true || j['actor_is_employee'] == 1,
      at: t(j['created_at']),
      finishedAt: t(j['finished_at']),
      note: (j['note'] ?? '').toString().trim().isEmpty ? null : j['note'].toString().trim(),
    );
  }
}
