import 'package:flutter/foundation.dart';

import '../api/company_route.dart';
import '../api/receipt_settings_api.dart';
import '../core/util/msg_format.dart';

/// «شكل المبالغ والتاريخ» (١٣ ديسمبر): اختيار الوكيل لرسائله ([MsgFormat]) من إعدادات الوصل (`msg_format` — يقرؤها الموظّف أيضاً،
/// مخبّأةٌ ٥ دقائق لكلّ شركة في [ReceiptSettingsApi.fetch]). [companyKey] شركة المشترك في «كل الشركات» (بلا مفتاح ⇒ المفتوحة).
/// لم يختر، أو تعذّرت القراءة، أو تأخّرت أكثر من [wait] ⇒ null — والنصّ كما كان حرفاً.
class MsgFormatStore {
  MsgFormatStore._();

  /// للاختبار: يحلّ محلّ القراءة من الخادم.
  @visibleForTesting
  static Future<MsgFormat?> Function(String? companyKey)? debugOverride;

  /// [wait] null ⇒ بلا مهلة (قراءةٌ مسبقة لا ينتظرها أحد).
  static Future<MsgFormat?> of(String? companyKey, {Duration? wait = const Duration(seconds: 2)}) async {
    final o = debugOverride;
    if (o != null) return o(companyKey);
    try {
      final f = CompanyRoute.pin(companyKey, ReceiptSettingsApi.fetch);
      final s = wait == null ? await f : await f.timeout(wait, onTimeout: () => null);
      return s?.msgFormat;
    } catch (_) {
      return null;
    }
  }

  /// [text] بصيغتَي شركة [companyKey] — ما يُرى قبل الإرسال هو ما يصل (والخادم لا يغيّره ثانيةً: متساوية القوى).
  static Future<String> format(String text, String? companyKey) async => formatMsgText(text, await of(companyKey));
}
