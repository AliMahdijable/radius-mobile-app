import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import '../core/platform/app_platform.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// قفل التطبيق بالبصمة / Face ID. التفعيل اختياري — لو الجهاز ما
/// عنده biometrics مسجلة، الـtoggle يبقى معطّلاً.
///
/// التخزين: مفتاح `bio.enabled` في الـsecure storage (مستقل عن
/// auth.* عشان ما ينمسح عند تسجيل الخروج). نقفل التطبيق عند فتحه
/// لو enabled = true و canAuthenticate = true.
class BiometricService {
  BiometricService._();

  static const _storage = FlutterSecureStorage(
    // ٢٠٢٦-٠٩-٢٢: `encryptedSharedPreferences` أُهمل في 10.x (‏Google
    // أهملت Jetpack Security) ويُزال في 11. والهجرة إلى التشفير
    // الجديد تجري تلقائيّاً عند أوّل قراءة.
    aOptions: AndroidOptions(
      // ٢٠٢٦-٠٩-٢٢ — `resetOnError` انقلب افتراضيّاً في 10.x من false إلى
      // true، وDart يرسله دائماً فلا تُقرأ قيمة جافا الافتراضيّة أبداً.
      // معناه أنّ أيّ خطأ قراءةٍ عابر يحذف المفتاح بدل أن يُبلّغ عنه —
      // فيتحوّل عطلٌ مؤقّت إلى فقدٍ دائمٍ صامت. نُبقي سلوك 9.2.4.
      resetOnError: false,
    ),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _kEnabled = 'bio.enabled';
  static final LocalAuthentication _auth = LocalAuthentication();

  /// true لو الجهاز يدعم البصمة وعنده على الأقل وحدة مسجلة.
  static Future<bool> canAuthenticate() async {
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) return false;
      final available = await _auth.canCheckBiometrics;
      return available;
    } on PlatformException {
      return false;
    }
  }

  /// أنواع الـbiometrics المتاحة (Face ID / Fingerprint / Iris).
  /// نستعملها للـlabel في الـsettings.
  static Future<List<BiometricType>> available() async {
    try {
      return await _auth.getAvailableBiometrics();
    } on PlatformException {
      return const [];
    }
  }

  static Future<bool> isEnabled() async {
    final v = await _storage.read(key: _kEnabled);
    return v == '1';
  }

  /// قبل التفعيل، نطلب من المستخدم يمسح بصمته كـsanity check —
  /// لو فشل ما نفعّل (يمنع الـlockout بسبب bio ما يشتغل).
  static Future<({bool ok, String? reason})> enable() async {
    if (!await canAuthenticate()) {
      return (ok: false, reason: tl('البصمة غير متاحة على هذا الجهاز'));
    }
    final passed = await authenticate(
      reason: tl('تأكد البصمة قبل تفعيل القفل'),
    );
    if (!passed) return (ok: false, reason: tl('لم يتم التحقق'));
    await _storage.write(key: _kEnabled, value: '1');
    return (ok: true, reason: null);
  }

  static Future<void> disable() => _storage.delete(key: _kEnabled);

  /// يُستدعى من الـSplash عند فتح التطبيق لو الـbiometric مفعّل.
  /// يرجع true لو نجحت المصادقة أو الـbio غير مفعّل أصلاً.
  static Future<bool> guard() async {
    if (!await isEnabled()) return true; // معطّل = لا حاجة
    if (!await canAuthenticate()) return true; // مش متاح، لا نقفل
    return authenticate(reason: tl('افتح التطبيق بالبصمة'));
  }

  static Future<bool> authenticate({required String reason}) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: AuthenticationOptions(
          // ويندوز (Windows Hello) يرفض biometricOnly ويُرمي — هناك البصمة أو الوجه أو الرمز.
          biometricOnly: !AppPlatform.isDesktop,
          stickyAuth: true,
        ),
      );
    } on PlatformException {
      return false;
    }
  }
}
