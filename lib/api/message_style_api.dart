import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/msg_format.dart';
import '../services/auth_storage.dart';
import 'api_client.dart';
import 'receipt_settings_api.dart';

/// «سُمك خطّ الرسائل» (٢ نوفمبر — الخادم server/messageStyle.js): العريض في رسائل واتساب وتلغرام لهذا الحساب —
///   GET /api/whatsapp/message-style/:adminId ⇒ {weight, options, previews}
///   PUT /api/whatsapp/message-style/:adminId {weight} (بصلاحيّة whatsapp.templates)
/// الدرجات: normal «عادي» · values «القيم عريضة» · bold «كلّها عريضة». المعاينة من الخادم بعلامات واتساب (`*…*` = عريض).
///
/// «شكل المبالغ والتاريخ» (١٣ ديسمبر — server/msgFormat.js): المسار نفسه يحمل اختيار الوكيل [currency]/[date] (null = لم يختر)
/// والخيارات ومعاينتها من الخادم ([formatPreviews]: currency/date/sample)؛ خادمٌ أقدم ⇒ [formats] = false (لا بطاقة صيغة).
class MessageStyle {
  const MessageStyle({
    required this.weight,
    required this.options,
    required this.previews,
    this.currency,
    this.date,
    this.formats = false,
    this.formatPreviews = const {},
  });
  final String weight;
  final List<String> options;
  final Map<String, String> previews;
  final String? currency;
  final String? date;

  /// الخادم يعرف الصيغتين (`currencies` بالردّ).
  final bool formats;

  /// `format_previews` كما أعادها الخادم: {currency: {iqd, dinar, da}, date: {ymd, dmy, words}, sample: {'dinar:words': …}}.
  final Map<String, Map<String, String>> formatPreviews;

  MessageStyle copyWith({String? weight, String? currency, String? date, bool clearCurrency = false, bool clearDate = false}) =>
      MessageStyle(
        weight: weight ?? this.weight,
        options: options,
        previews: previews,
        currency: clearCurrency ? null : (currency ?? this.currency),
        date: clearDate ? null : (date ?? this.date),
        formats: formats,
        formatPreviews: formatPreviews,
      );

  static const labels = {'normal': 'عادي', 'values': 'القيم عريضة', 'bold': 'كلّها عريضة'};

  static MessageStyle? fromJson(Object? d) {
    if (d is! Map) return null;
    final opts = (d['options'] is List ? (d['options'] as List).map((e) => e.toString()) : labels.keys).where(labels.containsKey).toList();
    final w = d['weight']?.toString() ?? 'normal';
    final p = d['previews'] is Map ? Map<String, dynamic>.from(d['previews'] as Map) : const <String, dynamic>{};
    final fp = d['format_previews'];
    return MessageStyle(
      weight: opts.contains(w) ? w : 'normal',
      options: opts.isEmpty ? labels.keys.toList() : opts,
      previews: {for (final e in p.entries) e.key: e.value?.toString() ?? ''},
      currency: MsgFormat.normCurrency(d['currency']),
      date: MsgFormat.normDate(d['date']),
      formats: d['currencies'] is List && d['dates'] is List,
      formatPreviews: {
        if (fp is Map)
          for (final e in fp.entries)
            if (e.value is Map) '${e.key}': {for (final x in (e.value as Map).entries) '${x.key}': x.value?.toString() ?? ''},
      },
    );
  }
}

class MessageStyleApi {
  MessageStyleApi._();

  /// يزيد بعد كلّ حفظٍ ناجح لـ«شكل المبالغ والتاريخ» (١٤ ديسمبر): ما قرأ الاختيار مسبقاً يعيد قراءته — صفحة مشتركٍ مفتوحة
  /// لحظة الاختيار («نسخ كلّ المعلومات»). يُسمع عبر [MsgFormatStore.changes].
  static final ValueNotifier<int> formatChanged = ValueNotifier<int>(0);

  static Future<String?> _path() async {
    final id = await AuthStorage.readAdminId();
    return id == null ? null : '/api/whatsapp/message-style/$id'; // كقوالب الواتساب (المعرّف بلا ترميز)
  }

  /// null ⇒ خادمٌ أقدم أو بلا صلاحيّة أو تعذّر — لا تُعرض البطاقة.
  static Future<MessageStyle?> load() async {
    final p = await _path();
    if (p == null) return null;
    try {
      final r = await ApiClient.dio.get<dynamic>(p);
      final b = r.data;
      return b is Map && b['success'] == true ? MessageStyle.fromJson(b['data']) : null;
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 message-style GET: $e');
      return null;
    }
  }

  /// «شكل المبالغ والتاريخ»: يحفظ [currency] أو [date] (الحقل المعطى وحده) ⇒ (ok, اختيار الخادم بعد الحفظ, error). وصل الطباعة
  /// و«نسخ المعلومات» والواتساب اليدويّ يقرؤون الاختيار من إعدادات الوصل ⇒ تُقرأ من جديد.
  static Future<({bool ok, MsgFormat? format, String? error})> saveFormat({String? currency, String? date}) async {
    final p = await _path();
    if (p == null) return (ok: false, format: null, error: 'انتهت الجلسة — سجّل الدخول');
    try {
      final r = await ApiClient.dio.put<dynamic>(p, data: {if (currency != null) 'currency': currency, if (date != null) 'date': date});
      final b = r.data;
      if (b is Map && b['success'] == true) {
        ReceiptSettingsApi.invalidate();
        formatChanged.value++;
        final d = b['data'] is Map ? b['data'] as Map : const {};
        return (
          ok: true,
          format: MsgFormat(currency: MsgFormat.normCurrency(d['currency']), date: MsgFormat.normDate(d['date'])),
          error: null,
        );
      }
      return (ok: false, format: null, error: (b is Map ? b['message']?.toString() : null) ?? 'تعذّر الحفظ');
    } on DioException catch (e) {
      final b = e.response?.data;
      final status = e.response?.statusCode;
      final msg = status == 400 && b is Map ? b['message']?.toString() : null;
      return (
        ok: false,
        format: null,
        error: msg ?? (status == 403 ? 'لا صلاحيّة لتعديل قوالب الرسائل' : 'تعذّر حفظ شكل المبالغ والتاريخ — أعد المحاولة'),
      );
    } catch (e) {
      return (ok: false, format: null, error: 'تعذّر حفظ شكل المبالغ والتاريخ — أعد المحاولة');
    }
  }

  /// يحفظ الدرجة ⇒ (ok, error).
  static Future<({bool ok, String? error})> save(String weight) async {
    final p = await _path();
    if (p == null) return (ok: false, error: 'انتهت الجلسة — سجّل الدخول');
    try {
      final r = await ApiClient.dio.put<dynamic>(p, data: {'weight': weight});
      final b = r.data;
      return b is Map && b['success'] == true ? (ok: true, error: null) : (ok: false, error: (b is Map ? b['message']?.toString() : null) ?? 'تعذّر الحفظ');
    } on DioException catch (e) {
      final b = e.response?.data;
      final status = e.response?.statusCode;
      final msg = b is Map ? b['message']?.toString() : null;
      return (ok: false, error: msg ?? (status == 403 ? 'لا صلاحيّة لتعديل قوالب الرسائل' : 'تعذّر الاتّصال — أعد المحاولة'));
    } catch (e) {
      return (ok: false, error: 'تعذّر الحفظ — أعد المحاولة');
    }
  }
}
