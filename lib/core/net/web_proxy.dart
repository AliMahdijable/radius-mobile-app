import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// يوجّه متصفّح صفحة الجهاز إلى وسيطها المحلّيّ ([DeviceWebRelay]) ما دامت مفتوحةً عبر «الدرع» — قناةٌ أصليّة لكلّ منصّة:
/// - أندرويد: `ProxyController` من androidx.webkit (WebView 72 فما فوق — كلّ هاتفٍ حديث) ⇒ `socks://127.0.0.1:<المنفذ>` (SOCKS4).
/// - آيفون 17 / ماك 14 فما فوق: `WKWebsiteDataStore.default().proxyConfigurations` ⇒ SOCKS5 — والأقدم لا يدعمه (false).
/// - ويندوز: بيئة WebView2 نفسها (`--proxy-server`) — [DeviceWebScreen] لا يمرّ بهذه القناة هناك.
/// false ⇒ النظام لا يدعم التوجيه: الصفحة تبقى مباشرةً (شبكة الجهاز وحدها) ويقال ذلك للمدير.
class WebProxy {
  WebProxy._();

  static const _ch = MethodChannel('com.mysvcs.rad_mysvcs/webproxy');

  /// للاختبار: بدل القناة.
  @visibleForTesting
  static Future<bool> Function(int port)? debugSet;
  @visibleForTesting
  static Future<void> Function()? debugClear;

  /// يُطبَّق قبل إنشاء متصفّح الصفحة (الآيفون يقرأ الإعداد عند فتح اتّصالاته).
  static Future<bool> set(int port) async {
    final f = debugSet;
    if (f != null) return f(port);
    try {
      return await _ch.invokeMethod<bool>('set', {'port': port}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// يُرفع عند إغلاق الصفحة — فلا تمرّ صفحاتٌ أخرى في التطبيق (الدفع، القارئ) بالوسيط.
  static Future<void> clear() async {
    final f = debugClear;
    if (f != null) return f();
    try {
      await _ch.invokeMethod<void>('clear');
    } catch (_) {}
  }
}
