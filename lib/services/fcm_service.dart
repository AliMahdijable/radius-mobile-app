import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../api/account_api.dart';
import '../api/api_client.dart';
import '../core/platform/app_platform.dart';
import '../models/app_notification.dart';
import 'account_service.dart';
import 'auth_storage.dart';
import 'desktop_push_service.dart';
import 'device_alerts_service.dart';
import 'inbox_service.dart';
import 'notif_sound_engine.dart';
import 'notif_sounds.dart';
import 'owner_broadcast_push.dart';
import 'app_version.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// FCM lifecycle: تسجيل/إلغاء توكن + معالجة الرسائل.
///
/// **متى تُستدعى:**
/// * `initAfterLogin()` — بعد `AuthStorage.saveSession()` مباشرة.
///   تُسجّل الـtoken لدى backend + تُركّب handlers الـforeground/opened.
/// * `unregister()` — قبل `AuthStorage.clear()` (logout).
///
/// **Handlers:**
/// * `onMessage` (foreground): يضيف للـinbox + يستدعي `onNotification`.
/// * `onMessageOpenedApp` (background tap): يضيف للـinbox + يستدعي
///   `onTap` (للـrouting).
/// * `getInitialMessage` (killed → tapped): نفس onMessageOpenedApp.
///
/// **Background messages** (killed/background بلا tap): OS يعرضها
/// كnotification نظام. الـinbox ما يستلمها إلا لو المستخدم فتح الـapp
/// وضغطها.
///
/// **thread-safety:** كل الـmutations على InboxService في الـmain isolate.
class FcmService {
  FcmService._();

  /// callback عند وصول إشعار foreground — الـUI يستعمله لعرض banner.
  /// null = لا banner (بس inbox).
  static void Function(AppNotification)? onForegroundNotification;

  /// callback عند tap إشعار (background→foreground أو killed→foreground).
  /// الـUI يستعمله للـrouting.
  static void Function(AppNotification)? onNotificationTap;

  /// حالة التركيب — نتفادى تسجيل مضاعف عند hot-reload.
  static bool _handlersRegistered = false;
  static StreamSubscription<RemoteMessage>? _onMessageSub;
  static StreamSubscription<RemoteMessage>? _onOpenedSub;
  static StreamSubscription<String>? _tokenRefreshSub;

  /// آخر token مُسجّل. نستعمله لتفادي إعادة الإرسال بلا داعٍ.
  static String? _lastRegisteredToken;

  /// آخر تسجيلٍ للشركة المفتوحة «المدير|التوكن» (٤ نوفمبر): التوكن نفسه بعد تبديل الشركة يُسجَّل لها من جديد — كان التكرار
  /// بالتوكن وحده فيبقى الهاتف للشركة السابقة حتى يُعاد تشغيل التطبيق، فيصله دفعها ونقرته تفتح شاشة المفتوحة.
  static String? _lastRegisteredKey;

  /// «إشعارات كلّ شركاتي» (٤ نوفمبر): التوكن مسجَّلٌ للحساب «uid|التوكن» — فيصل الهاتف دفع كلّ شركات الحساب باسمها.
  static String? _lastAccountKey;
  static String? _lastAccountToken;

  /// منفذ الاختبار: حساب Pro على الجهاز (Firebase uid) — null = لا حساب (موظّفٌ مباشر).
  @visibleForTesting
  static String? Function() accountUid = () => AccountService.currentUser?.uid;

  @visibleForTesting
  static Future<void> debugRegister(String token) => _registerToken(token);

  @visibleForTesting
  static Future<void> debugUnregisterAccount() => _unregisterAccount();

  @visibleForTesting
  static void debugReset() {
    _lastRegisteredToken = null;
    _lastRegisteredKey = null;
    _lastAccountKey = null;
    _lastAccountToken = null;
    accountUid = () => AccountService.currentUser?.uid;
    debugShowSystem = null;
    isAndroid = () => !kIsWeb && Platform.isAndroid;
  }

  /// قناة دفع الخادم (١٦ نوفمبر — المالك: «من يفتح المشترك تذكره شعار للتطبيق البرو مجاي يوصل»). الخادم يرسل كلّ دفعه على
  /// `mysvcs_fcm` (وهي في المانيفست قناةً افتراضيّة) لكنّ التطبيق لم يُنشئها قطّ ⇒ أندرويد يضعها في «متفرّقات» الاحتياطيّة بأهميّةٍ
  /// افتراضيّة: تصل للشريط بلا نافذةٍ منبثقة (مقيس على 3.0.20+185 بالمحاكي: channel=fcm_fallback_notification_channel، importance=3).
  /// تُنشأ هنا مرّةً بأهميّةٍ عالية (والمستخدم يملك تعديلها بعد ذلك من إعدادات الهاتف).
  static const channelId = 'mysvcs_fcm';
  static String get _channelName => tl('إشعارات الحساب');

  /// أنواعٌ تحتاج صوتاً ونافذةً منبثقة ولو كان التطبيق مفتوحاً: كانت شريطاً صامتاً ٤ ثوانٍ بلا أثرٍ في شريط الإشعارات فيفوت الوكيل.
  /// و«طلب شراء من المتجر» (٢٣ نوفمبر): مشتركٌ ينتظر وكيله كطلب التجديد. و«الصيانة والمبيعات» (٢٣ نوفمبر): أنجز الفريق مهمّةً
  /// أو تعذّرت (تحتاج قراره).
  static const urgentTypes = {'portal_ticket', 'renew_request', 'store_order', 'field_task'};

  @visibleForTesting
  static Future<void> Function(AppNotification n)? debugShowSystem;
  @visibleForTesting
  static bool Function() isAndroid = () => !kIsWeb && Platform.isAndroid;

  static Future<void> _ensureChannel() async {
    if (!isAndroid()) return;
    try {
      await DeviceAlertsService.instance.init();
      await FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(AndroidNotificationChannel(
            channelId,
            _channelName,
            description: tl('تذاكر المشتركين وطلبات التجديد وتنبيهات الحساب'),
            importance: Importance.high,
          ));
    } catch (e) {
      if (kDebugMode) debugPrint('FCM channel failed: $e');
    }
  }

  static bool _tapHooked = false;

  /// نقر إشعار النظام الذي أظهرناه والتطبيق مفتوح ⇒ وجهة الإشعار نفسها (المحادثة/الطلب)، وما ليس لنا يمرّ لمستقبِله السابق.
  static void _hookTap() {
    if (_tapHooked) return;
    _tapHooked = true;
    final prev = DeviceAlertsService.onTap;
    DeviceAlertsService.onTap = (r) {
      final p = r.payload;
      if (p != null && p.startsWith('fcm:')) {
        final id = p.substring(4);
        for (final n in InboxService.all) {
          if (n.id == id) {
            unawaited(InboxService.markRead(n.id));
            onNotificationTap?.call(n);
            return;
          }
        }
        return;
      }
      prev?.call(r);
    };
  }

  /// إشعار نظامٍ (صوت + نافذة منبثقة) والتطبيق مفتوح — أندرويد وحده (آيفون يعرضه بنفسه: خيارات العرض أعلاه).
  /// «أصوات الإشعارات» (٢٥ نوفمبر — الوكيل: «اشعارات صامتة بس بالجرس»): كلّ فئةٍ صوتها شغّال (إلّا الانتهاءات والنظام) ترنّ
  /// بقناتها ونغمتها، والإشعار التجريبيّ دائماً؛ والأنواع العاجلة القديمة كما كانت.
  static bool ringsInForeground(Map<String, dynamic> data, NotifSoundPrefs sounds) {
    final type = data['type'];
    if (type == kSoundTestType) return true;
    final cat = categoryOfData(data);
    if (cat == null) return urgentTypes.contains(type);
    if (!sounds.isOn(cat)) return urgentTypes.contains(type);
    return urgentTypes.contains(type) || cat.family != SoundFamily.reminders;
  }

  static final _collapseRe = RegExp(r'^[A-Za-z0-9:_.-]{1,64}$');

  /// مفتاح الطيّ من بيانات الإشعار (`collapse_key` — الخادم ١١ ديسمبر: «إشعارٌ واحد لكلّ مهمّة») أو null.
  @visibleForTesting
  static String? collapseKeyOf(Map<String, dynamic> data) {
    final v = data['collapse_key'];
    return v is String && _collapseRe.hasMatch(v) ? v : null;
  }

  /// موضع الإشعار بشريط أندرويد: بمفتاح الطيّ ⇒ (0، المفتاح) — الوسم نفسه الذي يعرض به أندرويد إشعار FCM والتطبيق مغلق
  /// (notify(tag, 0)) ⇒ الأحدث يحلّ محلّ سابقه مفتوحاً كان التطبيق أو مغلقاً؛ بلا مفتاح ⇒ كما كان (معرّف الرسالة، بلا وسم).
  @visibleForTesting
  static ({int id, String? tag}) systemSlotOf(AppNotification n) {
    final key = collapseKeyOf(n.data);
    return key == null ? (id: n.id.hashCode & 0x7FFFFFFF, tag: null) : (id: 0, tag: key);
  }

  /// ما يُرسل لـshow() بأندرويد: الموضع (systemSlotOf) وتفاصيل القناة والوسم — منفصلٌ ليُختبر بلا المكوّن الإضافيّ.
  @visibleForTesting
  static ({int id, AndroidNotificationDetails android}) androidNotificationOf(AppNotification n, NotifSoundPrefs sounds) {
    final cat = categoryOfData(n.data);
    final slot = systemSlotOf(n);
    return (
      id: slot.id,
      android: AndroidNotificationDetails(
        cat == null ? channelId : NotifSoundEngine.channelIdOf(cat, sounds),
        cat == null ? _channelName : cat.title,
        importance: Importance.high,
        priority: Priority.high,
        visibility: NotificationVisibility.public,
        tag: slot.tag,
      ),
    );
  }

  static Future<void> _showSystem(AppNotification n) async {
    final sounds = NotifSoundEngine.instance.current;
    if (!ringsInForeground(n.data, sounds)) return;
    final f = debugShowSystem;
    if (f != null) return f(n);
    if (!isAndroid()) return;
    try {
      _hookTap();
      final cat = categoryOfData(n.data);
      // القناة تُنشأ بنغمتها قبل أوّل استعمال — وإلّا أنشأها show() بصوت النظام وبقيت كذلك
      if (cat != null) await NotifSoundEngine.instance.ensureSynced();
      final a = androidNotificationOf(n, sounds);
      await FlutterLocalNotificationsPlugin().show(
        a.id,
        n.title,
        n.body,
        NotificationDetails(android: a.android),
        payload: 'fcm:${n.id}',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('FCM system notification failed: $e');
    }
  }

  @visibleForTesting
  static Future<void> debugForeground(RemoteMessage m) => _handleForeground(m);

  /// يجب استدعاؤها بعد نجاح تسجيل الدخول وحفظ الجلسة. آمنة الاستدعاء
  /// المتكرر (idempotent).
  static Future<void> initAfterLogin() async {
    // الحاسبة: لا FCM فيها (firebase_messaging بلا تطبيقٍ لويندوز) — إشعارات الخادم نفسها تُقرأ من DesktopPushService.
    if (AppPlatform.isDesktop) {
      unawaited(DesktopPushService.start());
      return;
    }
    // 1) اطلب الإذن — على Android يُمنح تلقائياً < API 33.
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (kDebugMode) {
        debugPrint('FCM permission: ${settings.authorizationStatus}');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('FCM requestPermission failed: $e');
      // لا نُوقف — العملية تكمّل حتى لو الـpermission في وضع مبهم.
    }

    // 1b) قناة الدفع بأهميّةٍ عالية (أندرويد) — قبل أن يصل أيّ دفع.
    await _ensureChannel();

    // 2) foreground presentation options (iOS)
    if (Platform.isIOS) {
      try {
        await FirebaseMessaging.instance
            .setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (_) {}
    }

    // 3) اجلب الـtoken وسجّله في backend
    await _fetchAndRegisterToken();

    // 4) استمع لتحديث الـtoken (يتجدّد أحياناً بعد fresh install/reinstall)
    _tokenRefreshSub ??=
        FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
      if (kDebugMode) debugPrint('FCM token refreshed');
      await _registerToken(newToken);
    });

    // 5) ركّب handlers مرة واحدة
    if (!_handlersRegistered) {
      _handlersRegistered = true;

      // foreground
      _onMessageSub = FirebaseMessaging.onMessage.listen(_handleForeground);

      // ضغط الإشعار بعد ما كان الـapp بالخلفية
      _onOpenedSub =
          FirebaseMessaging.onMessageOpenedApp.listen(_handleOpenedApp);

      // ضغط الإشعار وقت الـapp مقفول → يجيبنا مع initial message
      // (نستدعيه بعد أول build عشان يوصل onNotificationTap اللي انضبطت).
      // نأخّر بـmicrotask حتى الـUI يبني نفسه ويسجّل الـcallback.
      Future.microtask(() async {
        try {
          final initial = await FirebaseMessaging.instance.getInitialMessage();
          if (initial != null) {
            await _handleOpenedApp(initial);
          }
        } catch (e) {
          if (kDebugMode) debugPrint('FCM getInitialMessage failed: $e');
        }
      });
    }
  }

  /// عند تسجيل الخروج: نُلغي التوكن من backend + نطفي الـstreams.
  static Future<void> unregister() async {
    if (AppPlatform.isDesktop) {
      await DesktopPushService.stop();
      return;
    }
    final token = _lastRegisteredToken;
    if (token != null && token.isNotEmpty) {
      try {
        await ApiClient.dio.post<Map<String, dynamic>>(
          '/api/fcm/unregister',
          data: {'token': token},
        );
      } on DioException catch (e) {
        if (kDebugMode) {
          debugPrint(
              'FCM unregister failed: ${e.response?.statusCode} ${e.message}');
        }
      } catch (e) {
        if (kDebugMode) debugPrint('FCM unregister threw: $e');
      }
    }
    // «إشعارات كلّ شركاتي»: الهاتف لا يبقى للحساب بعد الخروج (هنا قبل خروج Firebase — توكن الحساب ما زال صالحاً).
    await _unregisterAccount();
    _lastRegisteredToken = null;
    _lastRegisteredKey = null;

    await _onMessageSub?.cancel();
    _onMessageSub = null;
    await _onOpenedSub?.cancel();
    _onOpenedSub = null;
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    _handlersRegistered = false;

    // احذف الـtoken من Firebase (يمنع الجهاز يستلم إشعارات جديدة
    // للحساب المسجّل السابق).
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }

  // ────────────────────────────────────────────
  // Internal
  // ────────────────────────────────────────────

  static Future<void> _fetchAndRegisterToken() async {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        if (kDebugMode) debugPrint('FCM: no token available');
        return;
      }
      await _registerToken(token);
    } catch (e) {
      if (kDebugMode) debugPrint('FCM getToken failed: $e');
    }
  }

  static Future<void> _registerToken(String token) async {
    await _registerCompany(token);
    await _registerAccount(token);
  }

  /// «إشعارات كلّ شركاتي»: التوكن للحساب — مرّةً لكلّ (حساب، توكن) في هذا التشغيل (والإقلاع التالي يجدّده فيبقى حديثاً).
  static Future<void> _registerAccount(String token) async {
    final uid = accountUid();
    if (uid == null || uid.isEmpty) return;
    final key = '$uid|$token';
    if (key == _lastAccountKey) return;
    if (await AccountApi.registerPush(token, _shortDeviceInfo())) {
      _lastAccountKey = key;
      _lastAccountToken = token;
    }
  }

  static Future<void> _unregisterAccount() async {
    final token = _lastAccountToken;
    _lastAccountKey = null;
    _lastAccountToken = null;
    if (token != null && token.isNotEmpty) await AccountApi.unregisterPush(token);
  }

  static Future<void> _registerCompany(String token) async {
    final adminId = await AuthStorage.readAdminId();
    final username = await AuthStorage.readAdminUsername();
    if (adminId == null || adminId.isEmpty) {
      if (kDebugMode) {
        debugPrint('FCM register skipped: no adminId in AuthStorage');
      }
      return;
    }
    final key = '$adminId|$token';
    if (key == _lastRegisteredKey) return;
    final deviceInfo = _shortDeviceInfo();
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/fcm/register',
        data: {
          'adminId': adminId,
          'adminUsername': username ?? '',
          'token': token,
          'deviceInfo': deviceInfo,
        },
      );
      final ok = r.data?['success'] == true;
      if (ok) {
        _lastRegisteredToken = token;
        _lastRegisteredKey = key;
        if (kDebugMode) debugPrint('FCM token registered ok');
        // «أصوات الإشعارات»: نغمة كلّ فئةٍ لهذا الجهاز (قنوات أندرويد / ملفّات الآيفون + الخريطة للخادم)
        unawaited(NotifSoundEngine.instance.onTokenRegistered(token, adminId));
      } else {
        if (kDebugMode) {
          debugPrint(
              'FCM register response: ${r.statusCode} ${r.data?['message']}');
        }
      }
    } on DioException catch (e) {
      if (kDebugMode) {
        debugPrint(
            'FCM register failed: ${e.response?.statusCode} ${e.message}');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('FCM register threw: $e');
    }
  }

  static String _shortDeviceInfo() {
    final os =
        Platform.isIOS ? 'iOS' : (Platform.isAndroid ? 'Android' : 'other');
    // رقم النسخة (٣ نوفمبر): الخادم يحذف تسجيلات النسخ الأقدم من الحدّ حين يُفعَّل إجبار التحديث (scripts/app_gate.js)
    final b = AppVersion.buildNumber;
    return b.isEmpty ? '$os v2' : '$os v2 b$b';
  }

  // ────────────────────────────────────────────
  // Message handlers
  // ────────────────────────────────────────────

  static Future<void> _handleForeground(RemoteMessage m) async {
    final n = _fromRemote(m);
    // «إشعار تجريبي على هاتفي»: إشعار نظامٍ بقناة فئته وحده — لا يدخل الجرس ولا شريط التطبيق
    if (m.data['type'] == kSoundTestType) {
      await _showSystem(n);
      return;
    }
    await InboxService.add(n);
    // «الإشعارات العامّة» (٢٥ نوفمبر): إشعار المالك وصل والتطبيق مفتوح ⇒ «شاهده» (النقر يُعالج بالموجّه)
    unawaited(OwnerBroadcastPush.reportSeen(m.data));
    onForegroundNotification?.call(n);
    await _showSystem(n);
  }

  static Future<void> _handleOpenedApp(RemoteMessage m) async {
    if (m.data['type'] == kSoundTestType) return; // التجريبيّ لا يفتح شيئاً
    final n = _fromRemote(m);
    await InboxService.add(n);
    // نُعلّمها كمقروءة تلقائياً — المستخدم رآها.
    await InboxService.markRead(n.id);
    onNotificationTap?.call(n);
  }

  static AppNotification _fromRemote(RemoteMessage m) {
    return AppNotification.fromFcmPayload(
      messageId: m.messageId,
      title: m.notification?.title,
      body: m.notification?.body,
      data: m.data,
    );
  }
}
