import 'dart:async' show TimeoutException;
import 'dart:io' show HandshakeException, HttpException, SocketException, TlsException, WebSocketException;

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show LiquidGlassWidgets;
import 'package:flutter/services.dart';

import 'core/platform/app_platform.dart';
import 'core/platform/desktop_layout.dart';
import 'core/platform/desk_ui_scale.dart';
import 'core/platform/display_size.dart';
import 'core/platform/desk_nav_guard.dart';
import 'firebase_options.dart';
import 'screens/notifications/in_app_notification_banner.dart';
import 'screens/splash_screen.dart';
import 'api/device_probe_api.dart';
import 'api/renew_requests_api.dart';
import 'api/tickets_api.dart';
import 'api/network_devices_api.dart';
import 'api/subscribers_api.dart';
import 'api/api_client.dart';
import 'core/net/network_watch.dart';
import 'services/app_resumed_signal.dart';
import 'services/device_alerts_service.dart';
import 'services/fcm_service.dart';
import 'services/notification_router.dart';
import 'services/inbox_service.dart';
import 'services/merged_bell.dart';
import 'services/locale_service.dart';
import 'services/manual_wa_prefs.dart';
import 'services/subscriber_usage_store.dart';
import 'screens/subscribers/subscriber_sort_prefs.dart';
import 'screens/subscribers/widgets/subscriber_card_mode.dart';
import 'services/notification_service.dart';
import 'services/active_company.dart';
import 'services/app_version.dart';
import 'services/badge_service.dart';
import 'services/client_diag.dart';
import 'services/windows_crash_report.dart';
import 'services/desktop_account_auth.dart';
import 'services/desktop_file_secure_storage.dart';
import 'services/permissions_service.dart';
import 'services/phone_output.dart';
import 'core/widgets/print_feedback.dart' show ReceiptPrintFeedback;
import 'core/widgets/swipe_back.dart' show SwipeBackPageTransitionsBuilder;
import 'services/print_prefs.dart';
import 'services/provider_service.dart';
import 'services/secure_storage_health.dart';
import 'services/self_deposit_sync.dart';
import 'services/theme_service.dart';
import 'services/update_gate.dart';
import 'theme/app_look.dart';
import 'theme/look.dart';
import 'theme/colors.dart';
import 'theme/spacing.dart';
import 'theme/typography.dart';
import 'core/l10n/iq_material_localizations.dart';
import 'theme/date_picker_theme.dart';
import 'theme/segmented_theme.dart';
import 'widgets/tablet_frame.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // «النت ينقطع ويرجع» (١٦ ديسمبر): تبدّل شبكة الهاتف ⇒ مقابس جديدة للطلبات، وتُوقظ إعادة ما لم يغادر الهاتف فوراً.
  if (!AppPlatform.isUnderTest) NetworkWatch.instance.start(onChange: ApiClient.onNetworkChanged);
  // الحاسبة: الخزنة ملفٌّ واحد بكتاباتٍ متتالية (desktop_file_secure_storage.dart) — قبل أيّ قراءة.
  // الماك: سلسلة المفاتيح ترفض التوقيع المحلّيّ؛ ويندوز: ملفّ الإضافة يتصادم فيضيع التوكن.
  if (AppPlatform.isMacDesktop) DesktopFileSecureStorage.installForMac();
  if (AppPlatform.isWindows) DesktopFileSecureStorage.installForWindows();
  // حجم الواجهة المختار على هذا الجهاز (تلقائيّ بحسب الشاشة إن لم يُختر) — قبل أوّل إطار فلا تقفز.
  if (AppPlatform.isDesktop) await DeskUiScale.load();

  // easy_localization يحتاج init قبل runApp — يحمّل الـcache ويتأكّد إن
  // الـstorage جاهز حتى الـsaveLocale يشتغل من اللحظة الأولى. مطلب
  // 2026-07-12: التطبيق يدعم عربي/إنجليزي مع حفظ اختيار المستخدم.
  //
  // هذي الوحيدة اللي تبقى منفصلة لأن runApp يعتمد على EasyLocalization
  // ككلمة widget أعلى الشجرة — لازم تكون جاهزة قبل ما ننشئه.
  await EasyLocalization.ensureInitialized();
  // رخص الخطوط المضمّنة (OFL) بصفحة التراخيص.
  AppLookPref.registerLicenses();

  // خزنة أندرويد التي لا تُفكّ (نسخة احتياطيّة مستعادة بلا مفتاحها) تُعالَج **قبل** أن تقرأ منها الخدمات
  // أدناه — وإلّا رمت كلّها وعلِق كلّ دخول (بلاغ ٢٠٢٦-١٠-١٥). فحصٌ صغير لا يرمي؛ السليمة لا يُمسّ فيها شيء.
  await SecureStorageHealth.healIfBroken()
      .timeout(const Duration(seconds: 8), onTimeout: () => false);

  // Perf 2026-08-05: كل الـinits التالية مستقلّة عن بعضها — نشغّلها
  // بالتوازي عبر Future.wait. كانت متتالية (~570-1290ms شاشة سوداء
  // قبل ظهور splash). الآن الوقت = مدّة أبطأ عمليّة، مو مجموعهم.
  // كل واحدة idempotent وتكتب في storage منفصل، فلا race conditions.
  // ٢٠٢٦-٠٩-٢٢ — حاجزٌ أخير. Future.wait تسقط عند أوّل رمية، ورمية
  // واحدة هنا تُنهي main قبل runApp: شاشةٌ سوداء في كلّ إقلاع بلا مخرج
  // إلّا إعادة التثبيت. وقراءات الخزنة ترمي فعلاً عند عطل KeyStore.
  // كلّ خدمةٍ تحمي نفسها أيضاً — وهذا يحمي من التي تُضاف غداً وتنسى.
  try {
  await Future.wait([
    // Theme — يحمّل تفضيل المستخدم قبل أول frame (يمنع light-flash → dark).
    ThemeService.load(),
    // «حجم العرض» على الهاتف (٢٠ نوفمبر) — قبل أوّل إطار فلا تقفز الواجهة. الحاسبة لها حجمها (DeskUiScale أعلاه).
    if (!AppPlatform.isDesktop) DisplaySizePref.load(),
    // «الخطّ» و«نمط التصميم» (V4، ٣٠ نوفمبر) — قبل أوّل إطار فلا يتبدّل الخطّ أمام العين. الهاتف والحاسبة معاً.
    AppLookPref.load(),
    // «عرض المشتركين» (١٥ ديسمبر): الكارت · متوسط · مختصر — قبل أوّل إطار فلا تقفز قائمة المشتركين.
    SubscriberCardModePref.load(),
    // «زجاجي» بمكتبة الزجاج السائل (تجربة ٣ ديسمبر): مظلّلاتها تُحمَّل قبل أوّل إطار فلا يومض الزجاج — عدا أندرويد (٩ ديسمبر):
    // ترجمتها هناك تعلق على هواتف PowerVR فيبقى التطبيق على الشعار ثمّ «لا يستجيب» ([GlassShaders]).
    if (GlassShaders.allowed) LiquidGlassWidgets.initialize(enablePerformanceMonitor: false),
    // Print prefs — نوع القالب الافتراضي (a4/pos) لأزرار طباعة الوصل.
    PrintPrefs.load(),
    // Version — من manifest حتى الشاشات تعرض synchronously.
    AppVersion.load(),
    // Permissions — يعيد تحميل الـcache من الجلسة السابقة للـgating.
    PermissionsService.init(),
    // Provider — يستعيد مزوّد الساس (EarthLink؟) فيصحّ حجب الشاشات فوراً
    // للدخول التلقائيّ قبل أن يردّ /api/auth/me.
    ProviderService.init(),
    // الشركة المفتوحة — شريطها أعلى MainShell جاهزٌ من أوّل إطار للدخول
    // التلقائيّ (بلا قفزة تخطيط حين يصل متأخّراً).
    ActiveCompany.init(),
    // Inbox — cache الإشعارات قبل أي رسالة FCM.
    InboxService.init(),
    // Badge — يزامن العدد على أيقونة التطبيق (iOS badge لا يتراكم للأبد).
    BadgeService.init(),
    // Device probe — snapshot cache لقائمة المشتركين (instant load).
    DeviceProbeApi.hydrateFromPrefs(),
    // Device alerts — client-side فقط (لا سيرفر). يحمّل الـalerts المحفوظة
    // + يهيّئ OS notifications channel. مطلوب قبل ما شاشة الأجهزة تشتغل.
    DeviceAlertsService.instance.init(),
    // 2026-08-26: تفضيل "الوضع اليدوي للواتساب" — يقرّر لو الإرسالات
    // الفرديّة تفتح واتساب المدير أو تمرّ عبر جلسة السيرفر. لازم يُقرأ
    // قبل الشاشات حتى الـchip يعرض الوضع الصحيح من اللحظة الأولى.
    ManualWaPrefs.init(),
    UsagePrefs.init(),
    // «يرجع على آخر ترتيب» (٣٠ نوفمبر): ترتيب كلّ تبويبٍ من تبويبات المشتركين كما تركه الوكيل — قبل أوّل إطار فلا يقفز الترتيب.
    SubscriberSortPrefs.init(),
    // ويندوز: جلسة حساب Pro المحفوظة (بلا شبكة) قبل أن تقرّر شاشة البداية.
    if (AppPlatform.isDesktop) DesktopAccountAuth.restore(),
    // Firebase — options baked في firebase_options.dart. Wrapped catchError
    // حتى TestFlight ما يصير white-screen لو plist مو registered.
    // 2026-08-05: أضفنا Crashlytics wiring داخل نفس الـchain — يبدأ
    // يجمع crashes فوراً بعد Firebase init. Zero overhead لو ما في crash.
    // ويندوز: لا Firebase (نسخته لويندوز «ليست للاستعمال الحقيقيّ»، ولا Crashlytics فيه) —
    // الحساب عبر DesktopAccountAuth، والأخطاء عبر _installDesktopErrorReport.
    if (!AppPlatform.isDesktop)
    Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform)
        .then((_) {
      NotificationService.markFirebaseReady(true);
      // Crashlytics: كل uncaught Flutter error يُرسل تلقائياً — وانقطاع الشبكة العابر «غير قاتل» (انظر transientNetworkError).
      FlutterError.onError = (details) => transientNetworkError(details.exception)
          ? FirebaseCrashlytics.instance.recordFlutterError(details)
          : FirebaseCrashlytics.instance.recordFlutterFatalError(details);
      // Crashlytics: كل uncaught async error يُرسل تلقائياً
      PlatformDispatcher.instance.onError = (error, stack) {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: !transientNetworkError(error));
        return true;
      };
      // Debug mode: نعطّل الإرسال حتى لا نضيف noise أثناء التطوير
      FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(!kDebugMode);
      if (SecureStorageHealth.healedThisRun) {
        FirebaseCrashlytics.instance.recordError('secure storage reset at startup', StackTrace.current,
            reason: 'SecureStorageHealth', fatal: false);
      }
    }).catchError((e) {
      if (kDebugMode) debugPrint('Firebase init failed: $e');
      NotificationService.markFirebaseReady(false);
    }),
  ]);
  } catch (e, st) {
    if (kDebugMode) debugPrint('🔴 تهيئة الإقلاع: $e\n$st');
  }

  if (AppPlatform.isDesktop) _installDesktopErrorReport();
  // ويندوز: كراشٌ أصليّ يُغلق البرنامج بلا سطر — نقرأ ما سجّله ويندوز عنه («Application Error») بعد الإقلاع ونرسله.
  WindowsCrashReport.schedule();
  _installDebugErrorAggregator();
  // إجبار التحديث (٣ نوفمبر): الخادم يقول أقلّ نسخة — الجواب يصل بعد أوّل إطار فتظهر الشاشة فوقه إن لزم
  UpdateGate.check().ignore();
  // «تحديث جديد» (٢٥ نوفمبر): العودة للتطبيق تسأل ثانيةً بمهلتها (٦ ساعات) — الدائرة الطافية تظهر بلا إعادة تشغيل
  AppResumedSignal.tick.addListener(() => UpdateGate.ensureFresh().ignore());

  runApp(
    EasyLocalization(
      // اللغتان المدعومتان (نتّبع نفس ثوابت LocaleService حتى المكوّنات
      // الأخرى تعتمد نفس المصدر). Fallback عربي — لغة التطبيق الأصلية.
      supportedLocales: LocaleService.supported,
      path: 'assets/translations',
      fallbackLocale: LocaleService.arabic,
      // startLocale: مطلب المستخدم 2026-07-12 — أوّل تشغيل يبدأ عربي
      // دائماً حتى لو جهاز الـOS إنجليزي. لو المستخدم بدّل لاحقاً،
      // saveLocale يحفظ اختياره فتبقى الجلسات التالية على الإنجليزي.
      startLocale: LocaleService.arabic,
      // saveLocale: EasyLocalization يحفظ اللغة في SharedPreferences
      // ويستعيدها عند التشغيل التالي — بدون كود إضافي.
      saveLocale: true,
      child: const MyServicesApp(),
    ),
  );
}


/// ويندوز بلا Crashlytics: كلّ خطأٍ جديد يصل الخادم مرّةً في التشغيل (سطرٌ في سجلّه عبر
/// ClientDiag، بلا هويّة) — بدونه لا نعرف ما يتعطّل على حاسبات الوكلاء.
/// انقطاعٌ عابر في الشبكة لا عطلٌ في التطبيق: الهاتف بلا إنترنت، أو خرج التطبيق للخلفيّة فقطع النظام مقابسه («Software
/// caused connection abort»)، أو ردٌّ من الوسيط على اتّصالٍ خامل («unsolicited response»)، أو مصافحة TLS انقطعت. التطبيق
/// لا يتوقّف عندها، وكانت تُسجَّل «Crash» قاتلة فتملأ Crashlytics ورسائل «Trending stability issues» اليوميّة (المالك ١ نوفمبر:
/// «شنو هاي هواي تجيني منها») — تبقى مسجّلةً لكن «غير قاتلة»، فتظهر الانهيارات الحقيقيّة وحدها.
@visibleForTesting
bool transientNetworkError(Object? e) {
  if (e is SocketException || e is HttpException || e is HandshakeException || e is TlsException) return true;
  if (e is WebSocketException || e is TimeoutException) return true;
  // package:http يغلّف SocketException بـClientException (غير مستورَد هنا). يُعرف من نصّه لا من اسم صنفه: «تشويش الكود»
  // (المالك ١٩ ديسمبر) يبدّل أسماء الأصناف (runtimeType ⇒ «Ki») فتسقط مقارنة الاسم، ونصّ الخطأ حرفٌ ثابت في مكتبة http
  // («ClientException: …») لا يمسّه التشويش — الحارس test/obfuscation_guard_test.dart.
  final m = e?.toString() ?? '';
  if (m.startsWith('ClientException')) {
    return m.contains('SocketException') || m.contains('Connection closed') || m.contains('HandshakeException');
  }
  return false;
}

void _installDesktopErrorReport() {
  final seen = <String>{};
  void report(Object error, StackTrace? stack, [String? phase]) {
    final raw = error.toString();
    // مرحلة الخطأ من فلاتر («while dispatching a platform message»، «during layout»…) — تفرّق كتابةً من رسمٍ من نقرة.
    final text = phase == null || phase.isEmpty ? raw : '[$phase] $raw';
    // مكان الخطأ في كودنا أوّلاً: «Null check operator…» وحده (٢٣ أكتوبر) لا يدلّ على شاشة.
    final where = desktopErrorWhere(stack);
    final key = '$where|${text.length > 160 ? text.substring(0, 160) : text}';
    if (seen.length > 50 || !seen.add(key)) return;
    ClientDiag.report('windows_error',
        code: error.runtimeType.toString(), message: where.isEmpty ? text : '$where | $text');
  }

  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    String? phase;
    try {
      phase = details.context?.toDescription();
      if (phase != null && phase.length > 60) phase = phase.substring(0, 60);
    } catch (_) {
      phase = null;
    }
    report(details.exception, details.stack, phase);
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    report(error, stack);
    return true;
  };
}

/// أوّل ثلاثة مواضع من كود التطبيق نفسه (`package:rad_mysvcs/…`) بملفّها وسطرها — بلا مسارات الجهاز
/// ولا قيم: يكفي لمعرفة الشاشة والسطر من سجلّ الخادم (الرسالة تُقصّ عند ٣٠٠ حرف).
@visibleForTesting
String desktopErrorWhere(StackTrace? stack) {
  if (stack == null) return '';
  final text = stack.toString();
  final re = RegExp(r'package:rad_mysvcs/([^ ):]+\.dart):(\d+)');
  final out = <String>[];
  for (final m in re.allMatches(text)) {
    final f = '${m.group(1)}:${m.group(2)}';
    if (!out.contains(f)) out.add(f);
    if (out.length == 3) break;
  }
  if (out.isNotEmpty) return out.join(' ← ');
  // خطأٌ داخل فلاتر نفسها بلا سطرٍ من كودنا (٢٥ نوفمبر: «RangeError (length): … 0: -1» من ويندوز بلا موضع — الكتابة
  // بمحرّر القوالب): أوّل ثلاثة مواضع من أيّ حزمة (flutter/… أو dart:…) — وإلّا لا يُعرف أين يُصلَح.
  final any = RegExp(r'\((?:package:|dart:)([^ ()]+?\.dart):(\d+)(?::\d+)?\)');
  for (final m in any.allMatches(text)) {
    final f = '${m.group(1)!.replaceFirst('flutter/src/', 'flutter/')}:${m.group(2)}';
    if (!out.contains(f)) out.add(f);
    if (out.length == 3) break;
  }
  return out.join(' ← ');
}

/// يطبع كلّ خطأ **فريد** مرّةً واحدة بأثره الكامل، ويكتم تكراره.
///
/// 🐛 سبب وجوده (2026-08-31): بلاغ فيضٍ لا ينقطع —
///   Failed assertion: '!semantics.parentDataDirty': is not true.
///   Null check operator used on a null value
///   Looking up a deactivated widget's ancestor is unsafe.
/// مئات السطور في الثانية. وفلاتر يطبع الخطأ كاملاً (بأثر المكدّس واسم
/// الودجة المسبِّبة) **مرّةً واحدة** ثمّ يكتفي بسطر «Another exception
/// was thrown» لكلّ تكرار. فالكتلة الوحيدة المفيدة تُدفن تحت آلاف
/// السطور خلال ثوانٍ، ويستحيل على أحد أن يعثر عليها.
///
/// وهذا يتفاقم بأنّ Crashlytics يستبدل `FlutterError.onError` أعلاه —
/// فنُغلّفه لا نستبدله: التقرير يستمرّ، ويُضاف إليه أثرٌ مقروء.
///
/// وضع التطوير حصراً: لا كلفة ولا ضجيج في نسخة الإصدار.
void _installDebugErrorAggregator() {
  if (!kDebugMode) return;
  final seen = <String, int>{};
  final downstream = FlutterError.onError;
  FlutterError.onError = (details) {
    // المفتاح النصّ لا الكائن: نفس الثابتة من موضعين مختلفين تُعدّ
    // خطأين، وهو المطلوب — الموضع هو ما يهمّ.
    final key = '${details.exceptionAsString()}|${details.library}';
    final n = (seen[key] ?? 0) + 1;
    seen[key] = n;
    if (n == 1) {
      debugPrint('\n🔴🔴🔴 خطأ فريد رقم ${seen.length} — الأثر الكامل تحته');
      FlutterError.dumpErrorToConsole(details, forceReport: true);
    } else if (n == 50 || n == 500 || n == 5000) {
      debugPrint('🔁 تكرّر الخطأ رقم ${seen.keys.toList().indexOf(key) + 1} '
          '$n مرّة: ${details.exceptionAsString().split('\n').first}');
    }
    downstream?.call(details);
  };
}

/// المرجع الأساسي للـNavigator — نستعمله لعرض الـInAppNotificationBanner
/// من داخل FcmService.onForegroundNotification (خارج شجرة الـwidgets).
final GlobalKey<NavigatorState> _appNavigatorKey = GlobalKey<NavigatorState>();

class MyServicesApp extends StatefulWidget {
  const MyServicesApp({super.key});

  @override
  State<MyServicesApp> createState() => _MyServicesAppState();
}

class _MyServicesAppState extends State<MyServicesApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // «شحن رصيد الصفحة»: رابط رجوع زين كاش التُقط ولم يصل الخادم (انقطاع/إغلاق
    // التطبيق) يُسلَّم عند الإقلاع والعودة للواجهة — لا ينتظر فتح شاشة الشحن.
    SelfDepositSync.start();
    // اربط الـFCM foreground handler بـBanner. نستعمل الـnavigator key
    // للـcontext لأن الـcallback يشتغل خارج شجرة الـwidgets.
    FcmService.onForegroundNotification = (n) {
      final ctx = _appNavigatorKey.currentContext;
      if (ctx != null) {
        InAppNotificationBanner.show(ctx, notification: n);
      }
    };

    // 🐛 كان `onNotificationTap` معلَّقاً بلا مُسنِد: ينقر المدير
    // إشعاراً **داخل صندوق الوارد** فيُفتح كرت المشترك، وينقر الإشعار
    // **نفسه** من شاشة القفل فيُفتح التطبيق على آخر شاشةٍ كان فيها
    // ولا شيء غير ذلك. المنطق كان موجوداً ومحبوساً في شاشةٍ واحدة.
    NotificationRouter.attach(_appNavigatorKey);
    // الوصل بالهاتف «صورة أو طباعة» (٨ نوفمبر): نافذة الاختيار من هنا — الوصل يُطبع من خدمةٍ بلا سياق
    PhoneOutput.navigatorKey = _appNavigatorKey;
    // «طابعة الوصولات» (بلوتوث / طابعة الجهاز، ٩ نوفمبر): «جاري الطباعة على …» طوال الوصل.
    ReceiptPrintFeedback.attach(_appNavigatorKey);
    FcmService.onNotificationTap = NotificationRouter.handle;
    // «طلبات التفعيل» (٤ نوفمبر): إشعار طلب تجديدٍ وصل (FCM بالواجهة أو تغذية الحاسبة — كلاهما يمرّ بالصندوق) ⇒ الجرس يعدّه فوراً.
    InboxService.changes.addListener(RenewRequestsState.onInboxChanged);
    // «التذاكر» (٩ نوفمبر): إشعار تذكرةٍ وصل ⇒ شارة «قوائم أخرى» تُقرأ فوراً.
    InboxService.changes.addListener(TicketsState.onInboxChanged);
    // «كل الشركات» (٢٦ ديسمبر): إشعار طلبٍ أو تذكرةٍ لشركةٍ غير المفتوحة ⇒ جرسها يُقرأ فوراً.
    InboxService.changes.addListener(MergedBell.onInboxChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// عند رجوع التطبيق من الخلفيّة (foreground):
  ///   1. مزامنة badge الأيقونة مع InboxService.unreadCount — iOS badge
  ///      يتراكم أحياناً لو وصلت push notifications متعدّدة والمدير ما
  ///      دخل التطبيق بينها.
  ///   2. إلغاء كاش قائمة المشتركين (TTL=45s) — لضمان أن الشاشات اللي
  ///      تجلب بعد الـresume تحصل على بيانات طازة من الـbackend حتى لو
  ///      الغياب كان أقل من 45 ثانية.
  ///   3. bump للـAppResumedSignal — كل شاشة تجلب بيانات (Dashboard،
  ///      SubscriberDetail، إلخ) تستمع لهذا الـtick وتنفّذ refresh صامت.
  ///      يعالج bug: بعد رجوع التطبيق من الخلفيّة، البيانات المعروضة
  ///      كانت stale لأن initState فقط يجلب مرّة واحدة (v1 كان يعالجها
  ///      عبر WidgetsBindingObserver على HomeScreen).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      BadgeService.sync();
      SubscribersApi.invalidateListCache();
      // اعتمادات الأجهزة مخبّأة ١٠ دقائق: ما عُدّل منها من مكانٍ آخر أثناء الغياب يُجلب بأوّل قراءة (١٤ ديسمبر)
      NetworkDevicesApi.expireCredentials();
      AppResumedSignal.bump();
    }
  }

  /// Triggered when the OS-level light/dark setting changes. We only
  /// need to repaint when the user has opted into `system` mode — in
  /// the explicit light/dark modes the OS toggle should be ignored.
  /// Bumping the notifier value (without changing it) forces the
  /// outer `ValueListenableBuilder` to rebuild and re-resolve the
  /// `AppColors._isDark` flag against the new platform brightness.
  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    if (ThemeService.notifier.value == ThemeMode.system && mounted) {
      // Notify listeners by reassigning the same value — ValueNotifier
      // only fires on `!=`, so we have to force a rebuild ourselves.
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // «الخطّ» و«نمط التصميم» (V4) مع المظهر: الثيم يُعاد بناؤه بخطّه، و[AppLookScope] تحت يعيد بناء ما لا يعتمد على الثيم.
    return ListenableBuilder(
      listenable: Listenable.merge([ThemeService.notifier, AppLookPref.font, AppLookPref.style]),
      builder: (context, _) {
        final mode = ThemeService.notifier.value;
        AppColors.setStyle(AppLookPref.style.value);
        // Resolve `system` mode against the platform brightness so that
        // AppColors getters and the system-chrome overlay paint with the
        // right palette right now — Theme.of(context) inside child trees
        // also matches because we pass `themeMode` to MaterialApp.
        final isDark = ThemeService.resolveIsDark(
          mode,
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
        );
        AppColors.setDarkMode(isDark);

        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarColor: AppColors.bg,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
          ),
        );

        // الترجمة (٣ ديسمبر): نصوص الواجهة المكتوبة بالعربيّ تتبع لغة التطبيق — tl() تقرأ هذا الرمز وقت البناء.
        AppLang.sync(context.locale.languageCode);
        return MaterialApp(
          title: 'MyServices Pro',
          // ويندوز: السحب بالفأرة يحرّك القوائم الأفقيّة والشرائح كما باللمس (فلاتر يحصره
          // افتراضيّاً باللمس على سطح المكتب).
          scrollBehavior: AppPlatform.isDesktop ? const _DesktopScrollBehavior() : null,
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          // مطلب 2026-07-12: اللغة تُقرأ من EasyLocalization لتصبح reactive
          // على tap زر التبديل. MaterialApp نفسه يحدّد Directionality
          // تلقائياً من الـlocale (ar → rtl, en → ltr) — أزلنا builder
          // اليدوي اللي كان يجبر rtl.
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          // أوّلاً: تقاويم Material بأسماء الأشهر العراقيّة («تشرين الأوّل» لا «أكتوبر»). Localizations يأخذ أوّل
          // مندوبٍ يدعم اللغة لكلّ نوع، فيسبق هذا مندوب فلاتر العربيّ ويرث منه كلّ ما سوى التواريخ.
          localizationsDelegates: [
            const IqMaterialLocalizationsDelegate(),
            ...context.localizationDelegates,
          ],
          // الحاسبة: الواجهة كلّها بحجمٍ يناسب الشاشة (DeskUiScaleScope) — فوق الـNavigator فتصغر النوافذ معها.
          // النقرة المزدوجة لا تفتح الصفحة مرّتين (DeskNavGuard): النقر يُمتصّ أثناء فتح صفحةٍ أو نافذة.
          // الهاتف (٢٥ ديسمبر): حارس القوائم وحده — ضغطة عنصر قائمةٍ أُغلقت أو أُزيلت لا تسدّ ما تحتها (DeskNavGuard.isMenuRoute).
          navigatorObservers: AppPlatform.isDesktop ? [_deskRootGuard] : [_menuRootGuard],
          // الهاتف: «حجم العرض» (DisplaySizeScope) يكبّر الواجهة كلّها بالاختيار، ولا ينزل العرض المنطقيّ تحت 320.
          builder: (context, child) => AppLookScope(child: DeskUiScaleScope(child: DisplaySizeScope(child: DeskNavGuardScope(child: MediaQuery.withClampedTextScaling(
            minScaleFactor: 0.9,
            maxScaleFactor: 1.2,
            // 🐛 بلاغ 2026-08-31: «كل المودلات الي بيها الكيبورد رقم ما
            // تكدر تخرج بالنقر ع أي مكان».
            //
            // لوحة الأرقام لا تحمل زرّ «تمّ» ولا «إدخال» — لا في iOS ولا
            // في أندرويد. فمن يفتحها يعلق ما لم يكن هناك من يستمع للنقر
            // خارج الحقل.
            //
            // وهنا لا في كلّ شاشة: `builder` يلفّ `Navigator` كلّه، فيغطّي
            // كلّ شاشة وكلّ حوار وكلّ مودل — الموجود منها والذي يُكتب
            // غداً. الترقيع شاشةً شاشةً كان سيترك ما يُضاف لاحقاً مكسوراً.
            //
            // ⚠️ `translucent` لا `opaque`: الأوّل يستقبل النقر **ولا
            // يبتلعه**، فيصل إلى ما تحته. عند الجذر يعني ذلك أنّ كلّ
            // زرّ وحقل يعمل كما كان، والفراغ وحده يُلغي التركيز.
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                final f = FocusManager.instance.primaryFocus;
                if (f != null && f.hasFocus) f.unfocus();
              },
              child: ValueListenableBuilder<bool>(
                valueListenable: DesktopLayout.shellActive,
                builder: (_, __, ___) => UpdateGateOverlay(child: TabletFrame(child: child ?? const SizedBox.shrink())),
              ),
            ),
          ))))),
          home: const SplashScreen(),
          navigatorKey: _appNavigatorKey,
        );
      },
    );
  }

  /// Build the ThemeData for a given brightness. We flip `AppColors`
  /// before reading the values so that even though `AppColors.bg` is a
  /// runtime getter, this call reflects whichever palette the caller
  /// wants — the bottom of the function restores the previous state so
  /// the outer paint sequence stays consistent.
  ThemeData _buildTheme(Brightness brightness) {
    final wasDark = AppColors.isDark;
    AppColors.setDarkMode(brightness == Brightness.dark);

    final base =
        brightness == Brightness.dark ? ThemeData.dark() : ThemeData.light();

    final theme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: AppColors.bg,
      // خطّ التطبيق كلّه من `AppType.family` — مصدر واحد، فتبديله
      // (Cairo → IBM Plex Sans Arabic في 2026-08-30) لا يتطلّب المرور
      // على الشاشات. Perf 2026-08-05: كان GoogleFonts يفتح network
      // fetch → text flash.
      // الآن apply(fontFamily: AppType.family) يستعمل الـfont المُضمَّن في
      // assets (see pubspec.yaml fonts section). Offline من اللحظة
      // الأولى، لا flash.
      textTheme: base.textTheme.apply(fontFamily: AppType.family),
      colorScheme: brightness == Brightness.dark
          ? ColorScheme.dark(
              primary: AppColors.brand,
              onPrimary: AppColors.onBrand,
              surface: AppColors.surface,
              onSurface: AppColors.textHi,
              error: AppColors.error,
            )
          : ColorScheme.light(
              primary: AppColors.brand,
              onPrimary: AppColors.onBrand,
              surface: AppColors.surface,
              onSurface: AppColors.textHi,
              error: AppColors.error,
            ),
      // ═══ حوارات التأكيد ═══
      // 37 حواراً موزّعاً على 20 ملفّاً كانت ترث ثيم Material الافتراضي:
      // نصف قطر 28 وخطّ Roboto-metrics وأزرار خارج السلّم. تنسيقها هنا
      // مرّة واحدة أرخص وأأمن من إعادة كتابة 37 موضعاً، ويشمل ما يُضاف
      // مستقبلاً تلقائيّاً.
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surfaceSheet,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Look.radius(R.xl)),
        ),
        insetPadding:
            const EdgeInsets.symmetric(horizontal: Sp.xxl, vertical: Sp.xxl),
        titleTextStyle: AppType.sheetTitle(),
        contentTextStyle:
            AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.6),
        actionsPadding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.lg),
      ),
      // أزرار الحوارات: ارتفاع وسلّم المخطّط بدل مقاسات Material.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, H.chip),
          padding: const EdgeInsets.symmetric(horizontal: Sp.xl),
          textStyle: AppType.button(),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Look.radius(R.md)),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, H.chip),
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
          foregroundColor: AppColors.textBody,
          textStyle: AppType.button(),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Look.radius(R.md)),
          ),
        ),
      ),
      // الرسائل الطافية (SnackBar) — كانت تأخذ زوايا Material الحادّة.
      // الخلفيّة `brandSurface` (#103D2E ثابت بالوضعين) لا `textHi`: الأخير
      // يصير فاتحاً بالمود الليلي فتطلع خلفيّة بيضاء + نصّ أبيض (مختفٍ).
      // ورتب `onBrand*` معايَرة أصلاً على `brandSurface` — فهذا اقترانها الصحيح
      // (أبيض على أخضر غامق 12.15:1 بالوضعين).
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.brandSurface,
        contentTextStyle: AppType.body(color: AppColors.onBrand),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
        ),
      ),
      // منتقي التاريخ والفترة بألوان التطبيق (كان فيروزيّاً بثيم Material الافتراضيّ).
      datePickerTheme: appDatePickerTheme(),
      // أزرار التبديل بنمط V4 (الزجاجي والمودرن؛ الأساسي كما هو) — theme/segmented_theme.dart
      segmentedButtonTheme: lookSegmentedTheme(),
      progressIndicatorTheme: lookProgressTheme(),
      splashFactory: InkSparkle.splashFactory,
      // «السحب للرجوع» (٣٠ نوفمبر): انتقال iOS نفسه + سحبٌ باتّجاه اللغة (العربي من اليمين لليسار، الإنجليزي بالعكس)
      // من الحافّة أو من أيّ مكانٍ بالصفحة، وبالصفحات التي تعترض رجوعها أيضاً — التفاصيل في core/widgets/swipe_back.dart.
      // الهاتفان وحدهما؛ ماك (الفأرة) على الأصل.
      // «زجاجي» (V4): كلّ صفحةٍ فوق خلفيّة الشفق الخاصّة بها — الصفحات شفّافة فيه، فلا تُرى السابقة من خلال الجديدة أثناء الانتقال.
      pageTransitionsTheme: Look.glass
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.iOS: LookPageTransitionsBuilder(SwipeBackPageTransitionsBuilder()),
                TargetPlatform.macOS: LookPageTransitionsBuilder(CupertinoPageTransitionsBuilder()),
                TargetPlatform.android: LookPageTransitionsBuilder(SwipeBackPageTransitionsBuilder()),
              },
            )
          : const PageTransitionsTheme(
              builders: {
                TargetPlatform.iOS: SwipeBackPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.android: SwipeBackPageTransitionsBuilder(),
              },
            ),
    );

    AppColors.setDarkMode(wasDark);
    return theme;
  }
}

/// مراقب الـNavigator الجذريّ للحاسبة ([DeskNavGuard]) — نسخةٌ واحدة تبقى عبر إعادة بناء MaterialApp.
final NavigatorObserver _deskRootGuard = DeskNavGuard.observer();
final NavigatorObserver _menuRootGuard = DeskNavGuard.menuObserver();

class _DesktopScrollBehavior extends MaterialScrollBehavior {
  const _DesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };
}
