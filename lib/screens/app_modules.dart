import '../api/company_account_api.dart';
import 'company_account/company_account_screen.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/cards_api.dart';
import '../api/field_team_api.dart';
import '../api/jtpay_api.dart';
import '../api/national_more_api.dart';
import '../api/receipts_archive_api.dart';
import '../api/auto_activate_api.dart';
import '../api/auto_extend_api.dart';
import '../api/disable_schedule_api.dart';
import '../api/debt_cutoff_api.dart' show DebtCutoffState;
import '../api/free_users_api.dart';
import '../api/renew_requests_api.dart';
import '../api/balance_requests_api.dart';
import '../api/sales_api.dart';
import '../api/sas_ftth_api.dart';
import '../api/self_deposit_api.dart';
import '../api/tickets_api.dart';
import '../core/util/format.dart';
import '../core/widgets/permission_locked.dart';
import '../services/app_resumed_signal.dart';
import '../services/permissions_service.dart';
import '../services/employee_visibility.dart';
import '../services/provider_limits.dart';
import '../models/merged_company.dart';
import '../services/provider_service.dart';
import '../theme/colors.dart';
import 'cards/cards_screen.dart';
import 'comms/comms_screen.dart';
import 'discounts/discounts_screen.dart';
import 'el/required_cards_screen.dart';
import 'el/transfer_screen.dart';
import 'employees/employees_screen.dart';
import 'expenses/expenses_screen.dart';
import 'field_team/field_team_screen.dart';
import 'debt_cutoff/dc_schedule_screen.dart';
import 'managers/el_managers_screen.dart';
import 'managers/managers_screen.dart';
import 'national/national_money_screen.dart';
import 'national/national_notes_screen.dart';
import 'national/national_reports_screen.dart';
import 'national/national_sessions_screen.dart';
import 'national/national_map_screen.dart';
import 'national/national_team_screen.dart';
import 'national/national_tickets_screen.dart';
import 'national/national_wallet_screen.dart';
import 'national/national_work_screen.dart';
import 'packages/packages_screen.dart';
import 'portal_settings/portal_settings_screen.dart';
import 'debts_import/debts_import_screen.dart';
import 'receipts/receipts_archive_screen.dart';
import 'auto_activate/auto_activate_screen.dart';
import 'auto_extend/auto_extend_screen.dart';
import 'disable_schedule/disable_schedules_screen.dart';
import 'free_users/free_users_screen.dart';
import 'renew/renew_requests_screen.dart';
import 'reports_screen.dart';
import 'sales/sales_screen.dart';
import 'sas_ftth/sas_ftth_screen.dart';
import 'settlements/settlements_screen.dart';
import 'subscriber_prices/subscriber_prices_screen.dart';
import 'tickets/ticket_widgets.dart';
import 'tickets/tickets_screen.dart';
import 'topup/fiberx_topup_screen.dart';
import 'topup/jtpay_screen.dart';
import 'topup/topup_screen.dart';
import 'balance_requests/sub_balance_request_screen.dart';
import '../widgets/merged_section.dart';
import '../services/merged_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// مجموعات القائمة الجانبيّة على الحاسبة — بترتيب الموقع (nav-config.ts).
enum AppModuleGroup { manage, finance, comms, customize, earthlink }

/// قسمٌ من «قوائم أخرى» كبيانات — مصدرٌ واحد لبطاقات الهاتف ولقائمة الحاسبة الجانبيّة، فالقفل
/// والإخفاء ([permShown]، المزوّد، مفاتيح الخادم) لا يُكتبان مرّتين.
class AppModule {
  const AppModule({
    required this.id,
    required this.group,
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.page,
    this.brandGlyph,
    this.locked = false,
    this.unavailable,
    this.badge,
    this.status,
  });

  final String id;
  final AppModuleGroup group;
  final IconData icon;
  final AppTone tone;

  /// لون علامة طرف ثالث للأيقونة وحدها (أخضر واتساب · أزرق تلغرام).
  final Color? brandGlyph;
  final String title;
  final String subtitle;
  final Widget Function() page;

  /// بلا صلاحيّة: بمكانه مقفلاً، والنقر رسالةٌ لا تنقّل.
  final bool locked;

  /// ميزةٌ لا تملكها الشركة (لا صلاحيّةٌ ناقصة) — السبب مكان الوصف. يتقدّم على [locked].
  final String? unavailable;

  /// عددٌ ينتظر صاحبه (غير المقروءة في «التذاكر») — رقمٌ صغير بجانب السهم. null/0 ⇒ لا شيء.
  final int? badge;

  /// حالٌ حيٌّ بلا رقم يُعرض تحت الاسم بصفوف «قوائم أخرى» (٣ ديسمبر — الصفّ لا يعرض إلّا الحيّ؛ الأرقام تُلتقط من [subtitle]
  /// وحدها): «متوقّف مؤقّتاً» للشحن، واسم المدير لطلب الرصيد. null ⇒ ما بـ[subtitle] من رقمٍ إن وُجد.
  final String? status;

  bool get isLocked => locked || unavailable != null;
}

/// ما تتغيّر به القائمة: الصلاحيّات، شارة الكارتات، المزوّد، حالة الشحن والمبيعات، العودة للتطبيق.
Listenable appModulesListenable() => Listenable.merge([
      // «حسابي مع الشركة» — يظهر حين يقول الخادم إنّ الشركة تعطي شيئاً
      CompanyAccountState.summary,
      PermissionsService.changes,
      CardsState.badge,
      ProviderService.changes,
      // «شحن رصيد الصفحة» — الاستماع نفسه يطلب حالتها إن كانت قديمة.
      SelfDepositState.gate,
      // «المبيعات» — الاستماع يطلب حالتها إن كانت قديمة (مفتاحٌ بالخادم).
      SalesState.gate,
      // «أرشيف الوصولات» — مفتاحٌ بالخادم (receipts_archive): الاستماع يطلب حاله إن كانت قديمة.
      ReceiptsArchiveState.gate,
      // «شحن من pay الجزيرة» — لشركات الجزيرة وحدها (لا سؤال لغيرها).
      JtpayState.gate,
      // «المشروع الوطني» داخل ساس الوطني — أقسام إضافة الساس (لا سؤال لغير ساس فور).
      SasFtthState.gate,
      // العودة للتطبيق ⇒ يُسأل ثانيةً (بمهلته) — فتشغيله من الخادم يظهر.
      AppResumedSignal.tick,
      // المشروع الوطنيّ: المفتاح التجريبيّ وقدرات مستخدم البوّابة — الاستماع يطلبها للوطنيّ وحده (لا نداء لغيره).
      NationalMoreState.gate,
      // «طلبات التفعيل» — المفتاح العامّ portal_renew وما يملكه المستخدم (الاستماع يطلبها).
      RenewRequestsState.gate,
      // «اليوزرات الفري» — المفتاح free_users للصفحة (الاستماع يطلب حاله).
      FreeUsersState.gate,
      // «التفعيل التلقائي» — المفتاح auto_activate للصفحة (الاستماع يطلب حاله؛ الموظّف بلا صلاحيّته لا يسأل).
      AutoActivateState.gate,
      // «التمديد التلقائي» (١٤ ديسمبر) — المفتاح auto_extend للصفحة (الاستماع يطلب حاله؛ الموظّف بلا «التمديد» لا يسأل).
      AutoExtendState.gate,
      // «التعطيل المجدول» — المفتاح disable_schedule للصفحة وشركتها (الاستماع يطلب حاله؛ الموظّف بلا عرض المشتركين ولا تعطيلهم لا يسأل).
      DisableScheduleState.gate,
      // «مواعيد الإيقاف» (١٦ ديسمبر) — «إيقاف المدينين» للصفحة ومفاتيح القسم (الاستماع يطلبها).
      DebtCutoffState.gate,
      // «التذاكر» — المفتاح العامّ portal_tickets وما يملكه المستخدم وأعدادها (الاستماع يطلبها)، وقائمة الجرس (رقم البطاقة منها أيضاً).
      TicketsState.gate,
      TicketsState.bell,
      // «الصيانة والمبيعات» — المفتاح field_team بالخادم وما يملكه المستخدم وأعداد المهامّ (الاستماع يطلبها).
      FieldTeamState.gate,
      // «طلب رصيد من مديرك» (٢٤ نوفمبر): قسم الفرعيّ (يظهر حين يقول الخادم إنّ مديره عندنا والمفتاح مفتوح) وعدد طلبات الأعلى
      // على «المدراء» — الاستماع يطلبهما.
      BalanceReqState.me,
      BalanceReqState.incoming,
    ]);

/// مفتاحا «المدراء» لموظّف ايرث لنك (٢٠ نوفمبر — الخادم server/earthlink/elManagers.js).
const _elManagerKeys = ['el_managers.view', 'el_managers.topup'];

/// الأقسام بترتيب الهاتف («قوائم أخرى»). الحاسبة ترتّبها بمجموعاتها.
List<AppModule> buildAppModules() {
  final stock = CardsState.badge.value;
  const rk = [
    'reports.financial',
    'reports.packages',
    'reports.activations',
    'reports.daily_activations',
    'reports.expenses',
    'reports.manager_debts',
    'reports.account_statement',
    'reports.sessions',
    'reports.activity_log',
  ];
  // «عرض الكارتات» (١٣ ديسمبر): مفتاحٌ مستقلّ عن التفعيل والتمديد ([Perms.canViewCards] يحكم القفل، ومعناه القديم لخادمٍ أقدم).
  const cardKeys = [Perms.cardsKey];
  // «التواصل» (٢٠ نوفمبر): التبليغات وحالة الرسائل وتلغرام — وما كان بقسم الواتساب في الإعدادات — بطاقةٌ واحدة؛ بنودها وأقفالها
  // وشروطها كما كانت لكلٍّ منها ([buildCommsEntries]).
  final comms = buildCommsEntries();
  const pkgKeys = ['packages.view', 'packages.edit_prices'];
  final cardsLocked = !Perms.canViewCards;
  // المشروع الوطنيّ على providerKit (watani، ٣١ أكتوبر — المالك: «الطلبات التذاكر هاي مهمه مموجوده كذلك المواضع الي متعلقة
  // بالمالية»): أقسام البوّابة نفسها كالموقع. الموظّف بلا مفتاحها يراها مقفلةً بمكانها.
  final national = ProviderService.isKit && ProviderService.parentIsZone;
  // ١ نوفمبر — المالك: «اقسام البوابة البقية افضل تمضي بيها وتكملها»: الجلسات و«فريقي» و«تقارير البوّابة» و«الإشعارات والإعلانات»
  // خلف مفتاح أقسام البوّابة للحساب (الخادم يقول beta — وإلّا لا تظهر؛ وموظّفٌ رفض الخادم سؤاله يراها بمكانها مقفلة). ومستخدم البوّابة
  // الذي لا يملك قسماً يراه بمكانه مقفلاً بسببه («لا صلاحيّة في البوّابة») — ومنها «الإيرادات» (CanQueryRevenues) — لا شاشة «تعذّر».
  final nat = national ? NationalMoreState.gate.value : null;
  final beta = national && (nat?.shown ?? false);
  // مفاتيح أقسام البوّابة للموظّف وحده (العقد §9): صاحب الحساب لا تقفله — قدراته من الخادم تجعل reports.sessions false (كي لا يظهر
  // تقرير جلسات الساس العامّ لحساب شركةٍ مُضافة) وهي لا تخصّ «الجلسات» هنا (مراجعة ١ نوفمبر: كان المالك يرى «الجلسات» مقفلة).
  bool natLocked(List<String> keys) => Perms.isEmployee && !Perms.hasAny(keys);
  return [
    // «المشروع الوطني» داخل ساس الوطني (١٩ نوفمبر — البصرة/الناصريّة؛ كالموقع /v2/national): أقسام إضافة الساس نفسها — التذاكر،
    // الطلبات، عروض الاشتراك، تفاصيل الاشتراك — بإطارٍ معزول عبر خادمنا. حين يحمل ساس الشركة أقسامها وحده (SasFtthState)، والموظّف
    // بلا «عرض المشتركين» يراه بمكانه مقفلاً (الخادم يعطيه الأقسام لهذا). «كل الشركات»: للمفتوحة وحدها.
    if (SasFtthState.visible && permShown(const ['subscribers.view']))
      AppModule(
        id: 'sas_ftth',
        group: AppModuleGroup.manage,
        locked: !Perms.has('subscribers.view'),
        icon: LucideIcons.landmark300,
        tone: AppTone.info,
        title: tl('المشروع الوطني'),
        subtitle: tl('التذاكر والطلبات وعروض الاشتراك وتفاصيل الاشتراك — من ساس الشركة'),
        page: () =>
            MergedSection.openOnly(title: tl('المشروع الوطني'), reason: tl('أقسام ساس الشركة المفتوحة وحدها'), child: SasFtthScreen()),
      ),
    if (national && permShown(const ['subscribers.view']))
      AppModule(
        id: 'national_work',
        group: AppModuleGroup.manage,
        locked: !Perms.has('subscribers.view'),
        icon: LucideIcons.listChecks300,
        tone: AppTone.warning,
        title: tl('المهامّ والطلبات'),
        subtitle: tl('طلبات التسجيل والنقل ومهامّ التركيب في بوّابة الوطني'),
        page: () => const NationalWorkScreen(),
      ),
    // «خريطة المشتركين» (٢ نوفمبر — كالموقع): المخطّط بالزونات والفاتات، ومواقعها على الخريطة والقمر الصناعيّ، والبحث
    if (national && permShown(const ['subscribers.view']))
      AppModule(
        id: 'national_map',
        group: AppModuleGroup.manage,
        locked: !Perms.has('subscribers.view'),
        icon: LucideIcons.map300,
        tone: AppTone.success,
        title: tl('خريطة المشتركين'),
        subtitle: tl('توزيع المشتركين على الزونات والفاتات، ومواقعها على الخريطة'),
        page: () => const NationalMapScreen(),
      ),
    if (national && permShown(const ['subscribers.view']))
      AppModule(
        id: 'national_tickets',
        group: AppModuleGroup.manage,
        locked: !Perms.has('subscribers.view'),
        icon: LucideIcons.headset300,
        tone: AppTone.info,
        title: tl('التذاكر'),
        subtitle: tl('تذاكر الدعم في بوّابة الوطني'),
        page: () => const NationalTicketsScreen(),
      ),
    if (beta)
      AppModule(
        id: 'national_sessions',
        group: AppModuleGroup.manage,
        locked: natLocked(const [NationalPerms.sessions]),
        unavailable: nat?.lockOf(const ['sessions']),
        icon: LucideIcons.activity300,
        tone: AppTone.success,
        title: tl('الجلسات'),
        subtitle: tl('المتّصلون الآن وغير المتّصلين في بوّابة الوطني'),
        page: () => const NationalSessionsScreen(),
      ),
    if (beta)
      AppModule(
        id: 'national_team',
        group: AppModuleGroup.manage,
        locked: natLocked(const [NationalPerms.team]),
        unavailable: nat?.lockOf(const ['team']),
        icon: LucideIcons.usersRound300,
        tone: AppTone.brand,
        title: tl('فريقي'),
        subtitle: tl('مستخدمو حسابك في بوّابة الوطني وحدود محافظهم'),
        page: () => const NationalTeamScreen(),
      ),
    // «محفظتي» قسمٌ بنفسها كالبوّابة (١ نوفمبر — المالك: حركات التفعيل لا تظهر): الرصيد والعمولة وكلّ حركات محفظتي لآخر ٣٠ يوماً،
    // و«التحويلات» حين يملكها الحساب. و«الإيرادات» (كانت «الحركات الماليّة» بتبويب «محفظتي») حركات التفعيل بكلّ طرق الدفع.
    if (national && permShown(const ['reports.financial']))
      AppModule(
        id: 'national_wallet',
        group: AppModuleGroup.finance,
        locked: !Perms.has('reports.financial'),
        icon: LucideIcons.walletCards300,
        tone: AppTone.brand,
        title: tl('محفظتي'),
        subtitle: tl('رصيدك وحركات محفظتك في بوّابة الوطني'),
        page: () => const NationalWalletScreen(),
      ),
    if (national && permShown(const ['reports.financial']))
      AppModule(
        id: 'national_money',
        group: AppModuleGroup.finance,
        locked: !Perms.has('reports.financial'),
        // البوّابة تردّ 403 للإيرادات حين لا يملك المستخدم CanQueryRevenues (حساب المالك ١ نوفمبر) ⇒ بمكانها مقفلةً بسببها
        unavailable: nat?.lockOf(const ['revenue']),
        icon: LucideIcons.receiptText300,
        tone: AppTone.success,
        title: tl('الإيرادات'),
        subtitle: tl('حركات التفعيل بكلّ طرق الدفع في بوّابة الوطني'),
        page: () => const NationalMoneyScreen(),
      ),
    // «المشتركون حسب الزون» من قائمتنا (لا قفل من البوّابة)، و«تقرير الجلسات» يُقفل داخل الصفحة وحده حين لا تعطيه البوّابة
    if (beta)
      AppModule(
        id: 'national_reports',
        group: AppModuleGroup.finance,
        locked: natLocked(const [NationalPerms.zonesReport, NationalPerms.sessionsReport]),
        icon: LucideIcons.chartColumn300,
        tone: AppTone.info,
        title: tl('تقارير البوّابة'),
        subtitle: tl('المشتركون الفعّالون والمنتهون لكلّ زون، وتقرير الجلسات'),
        page: () => const NationalReportsScreen(),
      ),
    if (beta)
      AppModule(
        id: 'national_notes',
        group: AppModuleGroup.comms,
        locked: natLocked(const [NationalPerms.notes]),
        unavailable: nat?.lockOf(const ['notifications', 'announcements']),
        icon: LucideIcons.megaphone300,
        tone: AppTone.brand,
        title: tl('الإشعارات والإعلانات'),
        subtitle: tl('جرس بوّابة الوطني — للقراءة، لا تُعلَّم مقروءةً هناك'),
        page: () => const NationalNotesScreen(),
      ),
    // «كيف أسوّي؟» صار زرّاً في الأعلى بكلّ التبويبات (TopActions) — لا بطاقة هنا (المالك ٢٠ أكتوبر).
    // مطلب 2026-08-12: التقارير صارت أوّل عنصر. مفتوحةٌ لأي مدير عادي، وللموظّف لو عنده أي
    // صلاحيّة reports.*، وإلّا فمقفلة بمكانها.
    if (permShown(rk))
      AppModule(
        id: 'reports',
        group: AppModuleGroup.finance,
        locked: !Perms.hasAny(rk),
        icon: LucideIcons.chartLine300,
        tone: AppTone.success,
        title: 'nav.reports'.tr(),
        subtitle: 'more.reports_hint'.tr(),
        page: () => const ReportsScreen(),
      ),
    if (permShown(const ['reports.expenses', 'reports.expenses_add']))
      AppModule(
        id: 'expenses',
        group: AppModuleGroup.finance,
        locked: !Perms.canOpenExpenses, // «صلاحيّات المصروفات»: بالعرض أو بالإضافة وحدها
        icon: LucideIcons.receipt300,
        tone: AppTone.warning,
        title: 'more.expenses'.tr(),
        subtitle: 'more.expenses_hint'.tr(),
        // «كل الشركات» (٨ نوفمبر): الشركة المختارة بمكانها — القائمة والإضافة والتعديل والحذف لسيرفرها (expenses_routed)
        page: ExpensesScreen.mergedPage,
      ),
    // 2026-10-02: «تسوية الحساب» — صندوق المدير بجانب الصرفيات، فهي إدارةٌ تُنشئ سندات.
    if (permShown(const ['settlements.view']))
      AppModule(
        id: 'settlements',
        group: AppModuleGroup.finance,
        locked: !Perms.has('settlements.view'),
        icon: LucideIcons.handCoins300,
        tone: AppTone.brand,
        title: 'more.settlements'.tr(),
        subtitle: 'more.settlements_hint'.tr(),
        // «كل الشركات» (٨ نوفمبر): صندوق الشركة المختارة وتسويتها بمكانها (settlements_routed)
        page: SettlementsScreen.mergedPage,
      ),
    // ١١ نوفمبر: «أرشيف الوصولات» (المالك: «مرّات المدراء ينسون طباعته أو يفقدونه») — كلّ تفعيلٍ وتمديدٍ وتسديد ووصله: طباعة ما
    // لم يُطبع وإعادة ما ضاع برقمه. تظهر حين يقول الخادم إنّها مفتوحةٌ للحساب؛ الموظّف بلا «عرض المشتركين» يراها مقفلةً بمكانها.
    if (ReceiptsArchiveState.visible && permShown(const ['subscribers.view']))
      AppModule(
        id: 'receipts',
        group: AppModuleGroup.finance,
        locked: !Perms.has('subscribers.view'),
        icon: LucideIcons.receiptText300,
        tone: AppTone.info,
        title: ReceiptsArchiveScreen.title,
        subtitle: tl('اطبع ما لم يُطبع، وأعد طباعة وصلٍ ضاع برقمه نفسه'),
        page: ReceiptsArchiveScreen.mergedPage,
      ),
    // ٢٣ أكتوبر: «المبيعات» — موادّ الوكيل ومخزونه وبيعها نقداً أو على دين المشترك. تظهر حين يقول الخادم إنّها
    // مفتوحةٌ للحساب (مفتاحٌ مطفأ افتراضيّاً)؛ الموظّف بلا `sales.view` يراها مقفلةً بمكانها، والمقيَّد بمديرٍ فرعيّ بسببها.
    if (SalesState.visible && permShown(const ['sales.view']))
      AppModule(
        id: 'sales',
        group: AppModuleGroup.finance,
        locked: !Perms.has('sales.view'),
        unavailable: SalesState.gate.value!.scoped ? 'sales.scoped'.tr() : null,
        icon: LucideIcons.shoppingCart300,
        tone: AppTone.success,
        title: 'sales.title'.tr(),
        subtitle: 'sales.module_hint'.tr(),
        page: () => const SalesScreen(),
      ),
    // ٢٣ نوفمبر: «استيراد / تصدير الديون» (المالك: «اريد ينضاف مثل الويب للهاتف») — لصاحب الحساب وحده كالموقع (ownerOnly: لا يظهر
    // للموظّف أبداً — قرار ٢١ أكتوبر؛ الخادم يردّه OWNER_ONLY)، ولا للوطنيّ القديم (FTTH لا يخدمه كالموقع noFtth). «كل الشركات»: للمفتوحة.
    if (!Perms.isEmployee && !ProviderService.isFtth)
      AppModule(
        id: 'debts_import',
        group: AppModuleGroup.finance,
        icon: LucideIcons.fileSpreadsheet300,
        tone: AppTone.warning,
        title: DebtsImportScreen.title,
        subtitle: tl('Excel: صدّر الديون والمشتركين، أو طبّق ديون ملفٍّ بالجملة'),
        page: () => MergedSection.openOnly(
            title: DebtsImportScreen.title,
            reason: tl('الاستيراد والتصدير للشركة المفتوحة وحدها — افتحها من «شركاتي»'),
            child: DebtsImportScreen()),
      ),
    // ١٨ أكتوبر: «شحن رصيد الصفحة» — يظهر حين يقول الخادم إنّ الميزة مفتوحة لهذا الحساب، وما لا
    // يُتاح يبقى بمكانه مقفلاً **بسببه** (الموظّف، ايرث لنك، الوطنيّ، صفحةٌ بلا إيداع، بلا وسائل).
    // «طلب رصيد من مديرك» (٢٤ نوفمبر — المالك: «قسم خاص به. هذا القسم اذا ماكو مدير فرعي ينختفي»): لصفحةٍ هي مديرٌ فرعيّ مديره
    // صفحةٌ عندنا مفتوحٌ لها المفتاح — وغيرها لا يراه أصلاً. الموظّف يراه بمكانه مقفلاً (الطلب لمدير الصفحة).
    if (BalanceReqState.me.value.enabled)
      AppModule(
        id: 'balance_request',
        group: AppModuleGroup.finance,
        locked: !BalanceReqState.me.value.canRequest,
        icon: LucideIcons.handCoins300,
        tone: AppTone.brand,
        title: tl('طلب رصيد من مديرك'),
        subtitle: tl('مديرك {0} — اطلب رصيداً وأرسل صورة الحوالة', [BalanceReqState.me.value.parent?.title ?? '']),
        status: BalanceReqState.me.value.parent?.title == null ? null : tl('مديرك {0}', [BalanceReqState.me.value.parent!.title]),
        page: () => MergedSection.openOnly(
            title: tl('طلب رصيد من مديرك'), reason: tl('طلب الرصيد للصفحة المفتوحة وحدها — افتحها من «شركاتي»'), child: SubBalanceRequestScreen()),
      ),
    // «حسابي مع الشركة» (١٤ ديسمبر): يظهر حين تعطي شركة الصفحة شيئاً من حوالاتها أو ديونها (حارس الخادم)؛ الموظّف بلا
    // reports.financial يراه مقفلاً بمكانه كالرصيد.
    if (CompanyAccountState.summary.value?.visible ?? false)
      AppModule(
        id: 'company_account',
        group: AppModuleGroup.finance,
        locked: !Perms.has('reports.financial'),
        icon: LucideIcons.arrowLeftRight300,
        tone: AppTone.brand,
        title: tl('حسابي مع الشركة'),
        subtitle: tl('حوالات الشركة لك وديونك عندها'),
        page: () => const CompanyAccountScreen(),
      ),
    if (SelfDepositState.visible)
      AppModule(
        id: 'topup',
        group: AppModuleGroup.finance,
        unavailable: topupCardLock(SelfDepositState.gate.value!),
        icon: LucideIcons.banknoteArrowUp300,
        tone: AppTone.success,
        title: tl('شحن رصيد الصفحة'),
        // «متوقّفٌ مؤقّتاً»: البطاقة مفتوحة لسجلّ العمليّات و«تحقّق» وحدهما.
        subtitle: ProviderService.isFiberx
            ? tl('زين كاش أو كي كارد — يُضاف لمحفظة فايبر اكس')
            : SelfDepositState.gate.value!.block == SelfDepositBlock.paused
                ? tl('متوقّف مؤقّتاً — تابِع عمليّاتك التي لم تُحسم')
                : tl('زين كاش أو كارت تعبئة — يُضاف لرصيد صفحتك بالساس'),
        status: !ProviderService.isFiberx && SelfDepositState.gate.value!.block == SelfDepositBlock.paused
            ? tl('متوقّف مؤقّتاً — تابِع عمليّاتك التي لم تُحسم')
            : null,
        // «كل الشركات» (٨ نوفمبر): للمفتوحة وحدها — الشحن مالٌ يُضاف لرصيد صفحتها (لا يُوجَّه)
        page: () => MergedSection.openOnly(
            title: tl('شحن رصيد الصفحة'),
            reason: 'merged.reason_topup'.trm(),
            child: ProviderService.isFiberx ? const FiberxTopupScreen() : const TopupScreen()),
      ),
    // ٣٠ أكتوبر: «شحن من pay الجزيرة» — لوكلاء شركة الجزيرة (jt لاسلكي / ftth فايبر) حين يقول الخادم إنّها
    // مفتوحة لحسابهم: تعبئة رصيد pay بزين كاش أو بطاقة ثمّ تحويله لصفحتهم بالساس أو لصفحة ثانية. الموظّف
    // يراها بمكانها مقفلةً بسببها. الهاتف وحده (صفحة الدفع تحتاج WebView يلتقط الرجوع).
    if (JtpayState.visible)
      AppModule(
        id: 'jtpay',
        group: AppModuleGroup.finance,
        unavailable: JtpayState.gate.value!.ownerOnly ? tl('لصاحب الصفحة فقط — اطلبه من مديرك') : null,
        icon: LucideIcons.walletCards300,
        tone: AppTone.success,
        title: tl('شحن من pay الجزيرة'),
        subtitle:
            JtpayState.gate.value!.paused ? tl('متوقّف مؤقّتاً — تابِع عمليّاتك التي لم تُحسم') : tl('زين كاش أو بطاقة ← رصيد pay ← صفحتك بالساس'),
        page: () => MergedSection.openOnly(title: tl('شحن من pay الجزيرة'), reason: 'merged.reason_topup'.trm(), child: const JtpayScreen()),
      ),
    // §١٢ «الكارتات» — مخزون كارتات التعبئة. الخادم يقول `enabled` في admin-widgets والبطاقة تتبعه،
    // ومجهولة الشارة لا تُظهرها. الموظّف يفتحه بـ«عرض الكارتات» (١٣ ديسمبر)، وبلاها يراه مقفلاً بمكانه: الخادم يرسل له
    // enabled:false مع reason:permission ([CardsBadge.byPermission]) كي يُخفيه التطبيق الأقدم بدل أن يفتحه فيُرفض.
    if (((stock?.enabled ?? false) || (stock?.byPermission ?? false)) && permShown(cardKeys))
      AppModule(
        id: 'cards',
        group: AppModuleGroup.manage,
        locked: cardsLocked,
        icon: LucideIcons.tickets300,
        tone: AppTone.brand,
        title: 'cards.title'.tr(),
        // ايرث لنك بلا سلاسل: مخزونها بالباقة وحدها.
        subtitle: cardsLocked || stock!.remaining == null
            ? (ProviderService.isEarthlink ? 'cards.module_hint_pkg' : 'cards.module_hint').tr()
            : (ProviderService.isEarthlink ? 'cards.module_hint_pkg_n' : 'cards.module_hint_n')
                .tr(namedArgs: {'n': formatIQD(stock.remaining!)}),
        // «كل الشركات» (٨ نوفمبر): كارتات الشركة المختارة — الساس وايرث لنك (الخادم b42e0dc). والشراء والنقل لشركة ساسٍ من هنا
        // (٢٦ ديسمبر) حين يعلنه خادمها، وإلّا للعرض بسببه — تقوله الشاشة نفسها ([CardsScreen] ⇐ MergedSectionBody.lockedText).
        page: () => MergedSection(
            perms: cardKeys,
            prefixes: const ['/api/v2/cards'],
            serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink,
            servesNote: 'merged.serves_sas_el'.trm(),
            lockTitle: 'cards.title'.tr(),
            child: const CardsScreen()),
      ),
    // «التواصل» (٢٠ نوفمبر — المالك: «القوائم صايره هوسه… اي شي يخص قوالب اعدادات واتساب حالات الارسال الجدولة ننقلاه بقسم
    // واحد»): بطاقةٌ تفتح بنوده — مقفلةٌ بمكانها إن قُفل كلّ بندٍ فيها، وتختفي إن لم يكن فيها بندٌ لهذا الدور.
    if (comms.isNotEmpty)
      AppModule(
        id: 'comms',
        group: AppModuleGroup.comms,
        locked: comms.every((e) => e.module.isLocked),
        icon: LucideIcons.messagesSquare300,
        tone: AppTone.brand,
        title: kCommsCardTitle,
        subtitle: kCommsCardHint,
        page: () => const CommsScreen(),
      ),
    // «التذاكر» (٩ نوفمبر — المالك: «للشركات كلها ما عدا الوطني»): تذاكر المشتركين من تطبيقهم — حين يُفتح المفتاح العامّ للحساب،
    // ومقفلٌ بمكانه لموظّفٍ بلا «التذاكر — العرض»، والمقيَّد بمديرٍ فرعيّ بسببه. الرقم **رقم الجرس نفسه** (مصدرٌ واحد —
    // [TicketsState.bellBadge] بقاعدة kTicketsBadgeRule: كلّ ما ينتظرك مرّةً واحدة).
    if (TicketsApi.servedByProvider && (TicketsState.gate.value?.available ?? false) && permShown(const ['tickets.view']))
      AppModule(
        id: 'tickets',
        group: AppModuleGroup.comms,
        locked: !Perms.has('tickets.view'),
        unavailable: TicketsState.gate.value!.scoped ? tl('لموظّفي الحساب كلّه') : null,
        icon: LucideIcons.ticket300,
        tone: AppTone.info,
        // «تذاكر المشتركين» بصفحة الوطنيّ — بجانب «التذاكر» لدعم بوّابته أعلاه (المالك ٢٣ نوفمبر)؛ وغيرها «التذاكر».
        title: ticketsSectionTitle(),
        subtitle: switch (TicketsState.bellBadge) {
          0 => tl('تذاكر مشتركيك من تطبيقهم — ردّ وتابع حتى الحلّ'),
          final n => ticketsBadgeLabel(n, TicketsState.badgeRule),
        },
        badge: TicketsState.bellBadge,
        page: TicketsScreen.mergedPage,
      ),
    // «الصيانة والمبيعات» (٢٣ نوفمبر — المالك: «كل مدير عنده قسم خاص به اللي هو قسم الصيانة»): الفريق الميدانيّ ومهامّه كالموقع —
    // حين يقول الخادم إنّه مفتوحٌ للحساب (المفتاح field_team)، ومقفلٌ بمكانه لموظّفٍ بلا صلاحيّة field.view (٢٦ نوفمبر)، والمقيَّد بمديرٍ
    // فرعيّ لا يراه (الخادم: available=false). FTTH القديم بلا قسم (الموقع noFtth). الرقم: بانتظار إسنادك.
    if (FieldTeamState.visible && !ProviderService.isFtth)
      AppModule(
        id: 'field_team',
        group: AppModuleGroup.manage,
        unavailable: FieldTeamState.canManage ? null : tl('تحتاج صلاحيّة «الصيانة والمبيعات» من مديرك'),
        icon: LucideIcons.hardHat300,
        tone: AppTone.warning,
        title: kFieldTeamTitle,
        subtitle: switch (FieldTeamState.gate.value?.waiting ?? 0) {
          0 => tl('مهامّ الصيانة والتركيب تصل فريقك على هواتفهم، وتتابعها هنا'),
          final n => tl('{0} بانتظار إسنادك — مهامّ فريق الصيانة والمبيعات', [n]),
        },
        badge: FieldTeamState.canManage ? FieldTeamState.gate.value?.waiting : null,
        page: FieldTeamScreen.mergedPage,
      ),
    // «اليوزرات الفري» (٢٦ نوفمبر — المالك: «تمام كلشي يعني تطبيق وويب»): يوزرات الشركة الفري تُباع شهريّاً — حين يقول الخادم إنّه
    // مفعّلٌ للصفحة (كالموقع useFreeNav)، ومقفلٌ بمكانه لموظّفٍ لا يملك «عرض اليوزرات الفري».
    if (FreeUsersState.on && permShown(const ['free.view']))
      AppModule(
        id: 'free_users',
        group: AppModuleGroup.manage,
        locked: !Perms.has('free.view'),
        icon: LucideIcons.gift300,
        tone: AppTone.success,
        title: FreeUsersScreen.title,
        subtitle: switch (FreeUsersState.gate.value?.summary?.endingSoon ?? 0) {
          0 => tl('بِع يوزرات الشركة الفري شهريّاً — يُطفأ تلقائيّاً عند انتهاء مدّته'),
          final n => tl('{0} ينتهي خلال يوم — يوزرات الشركة الفري المبيعة شهريّاً', [n]),
        },
        badge: FreeUsersState.gate.value?.summary?.endingSoon,
        page: FreeUsersScreen.mergedPage,
      ),
    // «التفعيل التلقائي» (١٠ ديسمبر): مشتركون يتفعّلون وحدهم بموعدهم بالدفع المختار وإشعارٍ قبلها — حين يقول الخادم إنّه مفتوحٌ للصفحة
    // (ساس)، ولمن يملك صلاحيّته (الموظّف بلاها لا يسأل فلا يظهر له — كاليوزرات الفري).
    if (AutoActivateState.on && permShown(const [kAaPerm]))
      AppModule(
        id: 'auto_activate',
        group: AppModuleGroup.manage,
        locked: !Perms.has(kAaPerm),
        icon: LucideIcons.calendarClock300,
        tone: AppTone.brand,
        title: AutoActivateScreen.title,
        subtitle: tl('مشتركون يُفعَّلون تلقائيّاً في موعدهم — ويصلك إشعار قبله'),
        page: AutoActivateScreen.mergedPage,
      ),
    // «التمديد التلقائي» (١٤ ديسمبر): مشتركون يُمدَّدون كلّ ليلة بالنقاط حتى حدّك — حين يقول الخادم إنّه مفتوحٌ للصفحة (ساس وايرث لنك)،
    // ومقفلٌ بمكانه لموظّفٍ بلا «التمديد».
    if (AutoExtendState.on && permShown(const [kAxPerm]))
      AppModule(
        id: 'auto_extend',
        group: AppModuleGroup.manage,
        locked: !Perms.has(kAxPerm),
        icon: LucideIcons.repeat300,
        tone: AppTone.brand,
        title: AutoExtendScreen.title,
        subtitle: tl('مشتركون يُمدَّدون كلّ ليلة إن لم يجدّدوا — بالنقاط حتى حدّك'),
        page: AutoExtendScreen.mergedPage,
      ),
    // «التعطيل المجدول» (١٢ ديسمبر): مشتركون يُعطَّلون بأوقاتٍ تحدّدها ويعودون تلقائيّاً — حين يقول الخادم إنّه مفتوحٌ للصفحة وشركتها
    // تسمح، ومقفلٌ بمكانه لموظّفٍ بلا «تعطيل الحساب».
    if (DisableScheduleState.on && permShown(const [kDsPerm]))
      AppModule(
        id: 'disable_schedule',
        group: AppModuleGroup.manage,
        locked: !Perms.has(kDsPerm),
        icon: LucideIcons.calendarOff300,
        tone: AppTone.warning,
        title: DisableSchedulesScreen.title,
        subtitle: tl('مشتركون يُعطَّلون في أوقاتٍ تحدّدها ويعودون تلقائيّاً'),
        page: DisableSchedulesScreen.mergedPage,
      ),
    // «مواعيد الإيقاف» (١٦ ديسمبر — المالك: «بالقوائم الأخرى نضيف قسم اللي ذولا اللي إحنا مسوي لهم جدولة إطفاء… ونقدر نأجل الإطفاء مالته… أو
    // نلغيه»): كلّ مواعيد الإيقاف بقائمةٍ واحدة — حين تكون «إيقاف المدينين» مفتوحةً للصفحة، ومقفلٌ بمكانه لموظّفٍ بلا «مواعيد الإيقاف — عرض».
    if ((DebtCutoffState.gate.value?.featureEnabled ?? false) && permShown(const ['debt_cutoff.view']))
      AppModule(
        id: 'debt_cutoff_schedule',
        group: AppModuleGroup.manage,
        locked: !(DebtCutoffState.gate.value?.canView ?? false),
        icon: LucideIcons.alarmClock300,
        tone: AppTone.warning,
        title: DcScheduleScreen.title,
        subtitle: tl('من سيُوقَف بسبب الدين ومتى — أجّل أو ألغِ بسببٍ يُسجَّل'),
        page: DcScheduleScreen.mergedPage,
      ),
    // «طلبات التفعيل» (٤ نوفمبر): طلبات تجديد المشتركين من تطبيقهم بصورة التحويل — حين يُفتح المفتاح العامّ للحساب، ومقفلٌ بمكانه
    // لموظّفٍ بلا «طلبات التفعيل»، والمقيَّد بمديرٍ فرعيّ بسببه (القسم يشمل كلّ مشتركي الحساب). الرقم: بانتظارك.
    if ((RenewRequestsState.gate.value?.access.available ?? false) && permShown(const ['renew_requests.use']))
      AppModule(
        id: 'renew_requests',
        group: AppModuleGroup.manage,
        locked: !Perms.has('renew_requests.use'),
        unavailable: RenewRequestsState.gate.value!.access.scoped ? tl('لموظّفي الحساب كلّه') : null,
        icon: LucideIcons.inbox300,
        tone: AppTone.warning,
        title: tl('طلبات التفعيل'),
        subtitle: RenewRequestsState.pending > 0
            ? tl('{0} بانتظارك — طلبات تجديد من تطبيق المشترك', [RenewRequestsState.pending])
            : tl('طلبات تجديد مشتركيك من تطبيقهم مع صورة التحويل'),
        page: RenewRequestsScreen.mergedPage,
      ),
    // ايرث لنك (٢٠ نوفمبر — المالك: «نفتحله قسم المدراء بس خاص بس ديون اخرى وشحن رصيد للمدراء… ماكو لا نقاط ولا سحب ولا تغير
    // معلومات» · «ولاتنسى صلاحيات الموظفين»): حساباته التابعة في ايرث لنك بعمليّتين. الموظّف بمفتاحيه (el_managers.view/topup — لا
    // managers.* التي كانت تفتح شاشة الساس)، وبلاهما بمكانه مقفلاً.
    if (ProviderService.isEarthlink) ...[
      if (!Perms.isEmployee || permShown(_elManagerKeys))
        AppModule(
          id: 'managers',
          group: AppModuleGroup.manage,
          locked: Perms.isEmployee && !Perms.hasAny(_elManagerKeys),
          icon: LucideIcons.userCog300,
          tone: AppTone.brand,
          title: 'more.managers'.tr(),
          subtitle: tl('شحن رصيد حساباتك التابعة وديونها الأخرى'),
          page: () => MergedSection.openOnly(
              title: 'more.managers'.tr(),
              reason: 'merged.reason_transfer'.trm(),
              serves: (c) => c.provider == MergedProvider.earthlink,
              servesNote: 'merged.serves_el'.trm(),
              child: const ElManagersScreen()),
        ),
    ]
    // المدراء والموظّفون: مفتاحان لا يُمنحان لموظّف ايرث لنك أصلاً — مخفيّان عنده ومقفلان عند غيره.
    else if (permShown(const ['managers.view']))
      AppModule(
        id: 'managers',
        group: AppModuleGroup.manage,
        locked: !Perms.has('managers.view'),
        // فايبر اكس: لا مدراء فرعيّين عندنا لحسابه بعد — بمكانه مقفلاً بالسبب لا «لا صلاحيّة». والشركة المُضافة: حساباتها
        // الفرعيّة عند مزوّدها بقدرة محوّله (managers.view) — بلاها السبب نفسه.
        unavailable: sessionIsFiberx
            ? tl('غير متاح لحساب فايبر اكس بعد')
            : (sessionIsKit && !Perms.isEmployee && !Perms.has('managers.view'))
                ? 'more.kit_unavailable'.tr(namedArgs: {'name': ProviderService.label})
                : null,
        icon: LucideIcons.userCog300,
        tone: AppTone.brand,
        title: 'more.managers'.tr(),
        // «طلبات الرصيد» من مدرائه الفرعيّين (٢٤ نوفمبر): العدد بجانب السهم والسطر يقوله
        subtitle: BalanceReqState.incoming.value > 0
            ? tl('{0} · {1} طلبات رصيد بانتظارك', ['more.managers_hint'.tr(), BalanceReqState.incoming.value])
            : 'more.managers_hint'.tr(),
        badge: BalanceReqState.incoming.value > 0 ? BalanceReqState.incoming.value : null,
        page: ManagersScreen.mergedPage,
      ),
    if (permShown(pkgKeys))
      AppModule(
        id: 'packages',
        group: AppModuleGroup.manage,
        // «ما يراه الموظّف» (٣٠ نوفمبر): شاشة التسعير — والسعر مخفيٌّ عنه ⇒ مقفلةٌ بمكانها كالصلاحيّة الناقصة (وكذا الخصومات والأسعار)
        locked: !Perms.hasAny(pkgKeys) || !Sees.prices,
        icon: LucideIcons.package300,
        tone: AppTone.brand,
        title: 'more.packages'.tr(),
        subtitle: 'more.packages_hint'.tr(),
        // «كل الشركات»: للمفتوحة وحدها — الأسعار لكلّ شركةٍ على حدة (نطاق التسعير لا يُوجَّه)
        page: () =>
            MergedSection.openOnly(title: 'more.packages'.tr(), reason: 'merged.reason_prices'.trm(), child: const PackagesScreen()),
      ),
    if (permShown(const ['discounts.view']))
      AppModule(
        id: 'discounts',
        group: AppModuleGroup.manage,
        locked: !Perms.has('discounts.view') || !Sees.prices,
        icon: LucideIcons.percent300,
        tone: AppTone.success,
        title: 'more.discounts'.tr(),
        subtitle: 'more.discounts_hint'.tr(),
        // «كل الشركات» (٢٥ ديسمبر — المالك على المؤجَّل: «سويهن كلهن»): صفّ الخصم لشركة الشريط يُعدَّل أو يُزال بورقة الخصم نفسها
        // (كتابة المشترك الواحد الموجَّهة) — والتطبيق الجماعيّ و«حذف الكل» يبقيان من صفحتها (لا كتابة جماعيّة موجَّهة).
        page: () => MergedSection(
            readOnly: true,
            prefixes: const ['/api/discounts', '/api/v2/discounts'],
            perms: const ['discounts.view'],
            lockTitle: 'more.discounts'.tr(),
            routedLine: DiscountsScreen.routedLine,
            child: const DiscountsScreen()),
      ),
    // «أسعار المشتركين» — سعر بيعٍ ثابت لمشتركٍ بعينه، بجانب الخصومات لأنّه أخوها.
    if (permShown(const ['subscriber_prices.view']))
      AppModule(
        id: 'subscriber_prices',
        group: AppModuleGroup.manage,
        locked: !Perms.has('subscriber_prices.view') || !Sees.prices,
        icon: LucideIcons.banknote300,
        tone: AppTone.brand,
        title: 'sp.title'.tr(),
        subtitle: 'sp.module_hint'.tr(),
        page: () =>
            MergedSection.openOnly(title: 'sp.title'.tr(), reason: 'merged.reason_prices'.trm(), child: const SubscriberPricesScreen()),
      ),
    if (permShown(const ['employees.view']))
      AppModule(
        id: 'employees',
        group: AppModuleGroup.manage,
        locked: !Perms.has('employees.view'),
        // فايبر اكس (٣١ أكتوبر) والشركات المُضافة (٣٠ أكتوبر، الخادم 03cc682): موظّفونا لحسابها — مفتوحٌ كايرث لنك.
        icon: LucideIcons.users300,
        tone: AppTone.brand,
        title: 'more.employees'.tr(),
        subtitle: 'more.employees_hint'.tr(),
        page: () => MergedSection(
            readOnly: true,
            prefixes: const ['/api/v2/employees'],
            perms: const ['employees.view'],
            lockTitle: 'more.employees'.tr(),
            child: const EmployeesScreen()),
      ),
    // بوابة المشترك — مفتوحةٌ لكلّ فاعل (الرمز يحتاجه الموظّف أيضاً)، والتخصيص داخلها بـ`settings.edit`.
    // الوطنيّ وحده بمكانه مقفلاً بالسبب.
    AppModule(
      id: 'portal',
      group: AppModuleGroup.customize,
      unavailable: ProviderService.hasSubscriberPortal ? null : 'portal.unavailable_company'.tr(),
      icon: LucideIcons.smartphone300,
      tone: AppTone.brand,
      title: 'portal.title'.tr(),
      subtitle: 'portal.subtitle_more'.tr(),
      page: PortalSettingsScreen.mergedPage,
    ),
    // ── ايرث لنك — لموزِّعي EarthLink وحدهم (من `ProviderService.isEarthlink`، لا صلاحيّة ساس).
    if (ProviderService.isEarthlink) ...[
      // كشف الإيداع لصاحب الحساب وحده (الخادم يردّ الموظّف بـ403 OWNER_ONLY). ٢٠ نوفمبر — المالك: «بعد قسم الارصده تحويل ميحتاج لان
      // رح يصير بالمدراء»: كانت «تحويل الرصيد» — الشحن للحسابات التابعة صار من «المدراء» (والتحويل القديم منها لمن لم تُفتح له بعد).
      if (!Perms.isEmployee)
        AppModule(
          id: 'el_transfer',
          group: AppModuleGroup.earthlink,
          icon: LucideIcons.receiptText300,
          tone: AppTone.brand,
          title: tl('كشف الحساب'),
          subtitle: tl('حركات رصيد الإيداع — الشحن للمدراء من «المدراء»'),
          page: () => MergedSection.openOnly(
              title: tl('كشف الحساب'),
              reason: 'merged.reason_transfer'.trm(),
              serves: (c) => c.provider == MergedProvider.earthlink,
              servesNote: 'merged.serves_el'.trm(),
              child: const ElTransferScreen(statementOnly: true)),
        ),
      // «الكارتات المطلوبة» — توقّع الكارتات والرصيد لمدّة؛ من «التقارير الماليّة».
      if (permShown(const ['reports.financial']))
        AppModule(
          id: 'el_required_cards',
          group: AppModuleGroup.earthlink,
          // «ما يراه الموظّف»: شاشةٌ كلّها كلفة الكارتات ⇒ مقفلةٌ بمكانها حين يُخفى السعر والكلفة
          locked: !Perms.has('reports.financial') || !Sees.prices,
          icon: LucideIcons.clipboardList300,
          tone: AppTone.brand,
          title: tl('الكارتات المطلوبة'),
          subtitle: tl('كم كارتاً ورصيداً تحتاج ليوم / ٣ أيام / أسبوع / شهر'),
          // ٨ نوفمبر (الخادم 99e1913): قراءةٌ موجَّهة لكلّ شركة ايرث لنك — غيرها «غير متاح» بسببه
          page: () => MergedSection(
              readOnly: true,
              perms: const ['reports.financial'],
              prefixes: const ['/api/v2/el/prepaid-needed'],
              serves: (c) => c.provider == MergedProvider.earthlink,
              servesNote: 'merged.serves_el'.trm(),
              lockTitle: tl('الكارتات المطلوبة'),
              child: const ElRequiredCardsScreen()),
        ),
    ],
  ];
}
