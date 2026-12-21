import 'package:flutter/material.dart';

import '../api/big_subscribers_api.dart';
import '../api/subscribers_api.dart';
import '../models/app_notification.dart';
import '../models/subscriber.dart';
import '../screens/employees/salary_due_card.dart';
import '../screens/field_team/field_ticket_task.dart';
import '../screens/national/national_ticket_push.dart';
import '../screens/whatsapp/connection_auto_widgets.dart';
import '../screens/network_devices/agent_alerts_screen.dart';
import '../screens/network_devices/fiber/fiber_push.dart';
import '../screens/notifications/inbox_screen.dart';
import '../screens/renew/renew_widgets.dart';
import '../screens/balance_requests/incoming_balance_requests_screen.dart';
import '../screens/balance_requests/sub_balance_request_screen.dart';
import '../screens/sales/sales_screen.dart';
import '../screens/reports/balance_period_push.dart';
import '../screens/reports/v2/activity_log_v2_screen.dart';
import '../screens/tickets/ticket_widgets.dart';
import '../screens/subscribers/subscriber_detail_screen.dart';
import '../screens/subscribers/widgets/pay_offers_strip.dart';
import '../screens/auto_activate/auto_activate_screen.dart';
import '../screens/auto_extend/auto_extend_screen.dart';
import '../screens/disable_schedule/disable_schedules_screen.dart';
import 'company_push.dart';
import 'owner_broadcast_push.dart';

/// يقرّر إلى أين يأخذ الإشعارُ المستخدم — **مصدرٌ واحد** يستعمله
/// النقرُ داخل صندوق الوارد والنقرُ من شاشة القفل معاً.
///
/// ── لماذا وُجد ────────────────────────────────────────────────
/// كان منطق التوجيه محبوساً داخل `InboxScreen`: ينقر المدير إشعاراً
/// **في الصندوق** فيُفتح كرت المشترك، وينقر **الإشعار نفسه** من شاشة
/// القفل فيُفتح التطبيق على آخر شاشةٍ كان فيها ولا شيء غير ذلك.
/// فـ`FcmService.onNotificationTap` كان معلَّقاً بلا مُسنِد.
///
/// والناقص لم يكن المنطق بل سلكاً يربط نقرة النظام به.
///
/// ── ولماذا صفُّ انتظار ────────────────────────────────────────
/// النقرة من **الإغلاق التامّ** تصل قبل أن يبني التطبيق أوّل شاشة
/// وقبل أن يتحقّق من الجلسة. فتنفيذها فوراً إمّا يضيع (لا Navigator
/// بعد) أو يفتح شاشةً على حسابٍ لم يُسجَّل دخوله. فتُحفَظ وتُنفَّذ
/// حين يُعلن التطبيق جاهزيّته.
class NotificationRouter {
  NotificationRouter._();

  static GlobalKey<NavigatorState>? _navKey;
  static bool _ready = false;
  static AppNotification? _pending;

  /// يُستدعى مرّةً عند بناء `MaterialApp`.
  static void attach(GlobalKey<NavigatorState> key) => _navKey = key;

  /// يُستدعى بعد اكتمال الدخول وبناء الشاشة الأولى.
  static void markReady() {
    _ready = true;
    final p = _pending;
    if (p != null) {
      _pending = null;
      handle(p);
    }
  }

  /// إشعار شركةٍ أخرى ينتظر رئيسيّتها بعد فتحها ([CompanyPush]).
  static void _defer(AppNotification n) => _pending = n;

  /// لم تُفتح (أُغلقت الورقة أو رُفض الدخول) ⇒ لا يبقى ينتظر.
  static void _undefer(AppNotification n) {
    if (identical(_pending, n)) _pending = null;
  }

  /// يُستدعى عند تسجيل الخروج — لئلّا تُفتح شاشةٌ لحسابٍ انتهى.
  static void reset() {
    _ready = false;
    _pending = null;
  }

  static Future<void> handle(AppNotification n) async {
    if (!_ready) {
      // آخر نقرةٍ هي المقصودة — لا نُكدّس طابوراً يفتح شاشاتٍ متتالية.
      _pending = n;
      return;
    }
    final nav = _navKey?.currentState;
    if (nav == null) {
      _pending = n;
      return;
    }

    // (−٢) «الإشعارات العامّة» (٢٥ نوفمبر): إشعار المالك ⇒ «شاهده» ورابط المتجر («حدّث الآن») إن كان — لا شركة ولا مشترك فيه
    if (await OwnerBroadcastPush.handleTap(n.data)) return;

    // (−١) «إشعارات كلّ شركاتي» (٤ نوفمبر): إشعارٌ لشركةٍ أخرى من شركات الحساب ⇒ ورقة «تبديل الشركة» تفتحها، ويُوجَّه هو
    //      فيها حين تُبنى رئيسيّتها ([markReady]). ليست من شركات الحساب، أو بلا شركة ⇒ كما كان.
    // (−١أ) «كل الشركات» (٢١ ديسمبر): تنبيه أجهزة شركةٍ غير المفتوحة والوضع مفعّل ⇒ «تنبيهات أجهزتي» لها بمكانها، بلا تبديل الشركة.
    if (await openAgentAlertPushMerged(nav, n.data)) return;

    if (await CompanyPush.redirect(nav, n, defer: _defer, undefer: _undefer)) return;

    // (٠) عطل ألياف ⇒ «العطل الآن» لأولته (لا مشترك واحد فيه).
    if (await openFiberPush(nav, n.data)) return;

    // (٠ب) تذكرةٌ من المشروع الوطني ⇒ «التذاكر» وفوقها ورقتها (قد تكون للزون لا لمشترك — لا كرت).
    if (await openNationalTicketPush(nav, n.data)) return;

    // (٠ب٢) «تنبيهات الوكيل»: جهازٌ/برجٌ/الشبكة طفى أو رجع ⇒ «تنبيهات أجهزتي».
    if (await openAgentAlertPush(nav, n.data)) return;

    // (٠ج) «تنبيه المشترك» بموافقتي: مشتركون بانتظار موافقتك ⇒ «تنبيهات المشتركين».
    if (await openConnAlertPush(nav, n.data)) return;

    // (٠د) «طلب تجديد اشتراك» من تطبيق المشترك ⇒ الطلب نفسه بصورته وإجراءاته (٤ نوفمبر).
    if (await openRenewRequestPush(nav, n.data)) return;

    // (٠د٢) «طلب رصيد من مديرك» (٢٤ نوفمبر): طلبٌ وصل الأعلى ⇒ «طلبات الرصيد» وفوقها الطلب؛ ردّه (شُحن/رُفض) ⇒ قسم الفرعيّ.
    if (await openBalanceRequestPush(nav, n.data, subScreen: () => const SubBalanceRequestScreen())) return;

    // (٠هـ) «التذاكر» (٩ نوفمبر): تذكرةٌ جديدة أو ردّ مشترك أو إلغاؤه ⇒ المحادثة نفسها (لا كرت المشترك).
    if (await openTicketPush(nav, n.data)) return;

    // (٠و) «عمليّات الموظّفين» (٢٣ نوفمبر): ما أجراه موظّف ⇒ «سجلّ الحركات» بفلتره وفترته.
    if (await openEmployeeOpsPush(nav, n.data)) return;

    // (٠و٢) «رواتب مستحقّة اليوم» (٢٦ نوفمبر): يوم راتب موظّفٍ أو أكثر ⇒ قسم الموظّفين.
    if (await openSalaryDuePush(nav, n.data)) return;

    // (٠و٣) «الفترة جاهزة للإغلاق» (١٩ ديسمبر): بلغ محصَّل فترة الشحن مبلغها ⇒ تفاصيل الفترة و«إغلاق الفترة؟» فوقها.
    if (await openBalancePeriodPush(nav, n.data)) return;

    // (٠ز) «متجر الوكيل» (٢٣ نوفمبر): طلب شراءٍ من مشترك ⇒ «المبيعات» على «المتجر» (الطلب في أوّل القائمة).
    if (await openStoreOrderPush(nav, n.data)) return;

    // (٠ح) «الصيانة والمبيعات» (٢٣ نوفمبر): أنجز الفريق مهمّةً أو تعذّرت ⇒ المهمّة نفسها بسجلّها.
    if (await openFieldTaskPush(nav, n.data)) return;

    // (٠ح٢) «التفعيل التلقائي» (١٠ ديسمبر): قريبٌ أو نتيجته ⇒ «التفعيل التلقائي» (كلّ المجدولين، والإلغاء لهالمرّة منه).
    if (await openAutoActivatePush(nav, n.data)) return;
    if (await openAutoExtendPush(nav, n.data)) return;

    // (٠ح٣) «التعطيل المجدول» (١٢ ديسمبر): تعذّر تعطيله بموعده أو تشغيله بنهايته ⇒ «التعطيل المجدول» (حاله و«شغّله الآن» منه).
    if (await openDisableSchedulePush(nav, n.data)) return;

    // (٠ط) «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر): طلبٌ جديد من تطبيق المشترك بانتظار موافقتك ⇒ قائمة الطلبات.
    if (await openPayOfferPush(nav, n.data)) return;

    // (١) حمولةٌ تحمل مشتركاً بعينه ⇒ افتح كرته. وهذا أدقّ من النوع:
    //     ملخّصٌ جماعيّ قد يحمل مشتركاً واحداً حين يكون وحده.
    final username = extractUsername(n);
    if (username != null) {
      final sub = await findSubscriber(username);
      if (sub != null) {
        await nav.push(MaterialPageRoute(
          builder: (_) => SubscriberDetailScreen(sub: sub),
        ));
        return;
      }
    }

    // (٢) وإلّا فالنوع يقرّر. والملخّصات الجماعيّة لا تخصّ مشتركاً
    //     واحداً، فوجهتها القائمة لا الكرت.
    final dest = destinationFor(n.kind);
    if (dest != null) onDestination?.call(dest);
  }

  /// صندوق الوارد — لنقر إشعار الحاسبة الذي يلخّص عدّة إشعارات (DesktopPushService). قبل الجاهزيّة لا شيء:
  /// البرنامج نفسه أظهر الإشعار فهو جاهزٌ عادةً.
  static Future<void> openInbox() async {
    final nav = _navKey?.currentState;
    if (!_ready || nav == null) return;
    await nav.push(MaterialPageRoute(builder: (_) => const InboxScreen(onTapNotification: handle)));
  }

  /// وجهةٌ عامّة يفسّرها الغلاف (التبويب + المرشِّح)، فلا يعرف هذا
  /// الملفّ شيئاً عن بنية التبويبات.
  static void Function(NotificationDestination dest)? onDestination;

  static NotificationDestination? destinationFor(NotificationKind k) =>
      switch (k) {
        NotificationKind.nearExpiryDigest =>
          NotificationDestination.subscribersNearExpiry,
        NotificationKind.expiredTodayDigest =>
          NotificationDestination.subscribersExpired,
        NotificationKind.managerDebt => NotificationDestination.managers,
        NotificationKind.managerBalance => NotificationDestination.managers,
        NotificationKind.nationalTicket => null,
        NotificationKind.other => null,
      };

  /// مفاتيح اسم المشترك التي يمرّرها الخادم — بنفس ترتيب أفضليّة
  /// صندوق الوارد حرفاً بحرف.
  static String? extractUsername(AppNotification n) {
    for (final k in const [
      'subscriber_username',
      'username',
      'subscriber',
      'user',
      'subscriber_id',
    ]) {
      final v = n.data[k]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  static Future<Subscriber?> findSubscriber(String usernameOrId) async {
    // الحساب الكبير: بحثٌ في الساس بدل القائمة الكاملة.
    if (await BigSubscribersApi.probe() > 0) {
      return BigSubscribersApi.findOne(idx: usernameOrId, username: usernameOrId);
    }
    final list = await SubscribersApi.loadAllWithOnline();
    if (list == null) return null;
    final needle = usernameOrId.toLowerCase();
    for (final s in list) {
      if (s.username.toLowerCase() == needle) return s;
    }
    for (final s in list) {
      if (s.idx == usernameOrId) return s;
    }
    return null;
  }
}

/// وجهةٌ مجرّدة — الغلاف يترجمها إلى تبويبٍ ومرشِّح.
enum NotificationDestination {
  subscribersNearExpiry,
  subscribersExpired,
  managers,
}
