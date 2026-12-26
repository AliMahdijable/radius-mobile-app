import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/auth_api.dart';
import '../api/el_deposit_password.dart';
import '../core/widgets/permission_locked.dart';
import '../services/app_version.dart';
import '../services/auth_storage.dart';
import '../services/locale_service.dart';
import '../services/permissions_service.dart';
import '../services/provider_service.dart';
import '../services/company_creds_store.dart';
import '../services/saved_profiles_store.dart';
import '../services/session_manager.dart';
import '../services/print_prefs.dart';
import '../services/theme_service.dart';
import '../theme/app_look.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_permissions_screen.dart';
import 'setup/section_help.dart';
import 'stories/feature_stories.dart';
import '../api/feature_stories_api.dart';
import 'setup/setup_guide.dart';
import '../api/gdrive_backup_api.dart';
import 'backup/drive_backup_screen.dart';
import 'devices/device_defaults_screen.dart';
import 'el/deposit_password_sheet.dart';
import 'account/account_gate_screen.dart';
import 'account/account_settings_card.dart';
import 'account/account_widgets.dart' show openPrivacyPolicy, openSupportPage;
import 'account/employee_login_screen.dart';
import '../services/employee_session.dart';
import 'comms/comms_screen.dart';
import 'manager_alias_sheet.dart';
import 'notifications_settings_screen.dart';
import 'print_templates/print_templates_screen.dart';
import '../api/message_exclusions_api.dart';
import '../services/merged_mode.dart';
import 'dashboard_design_screen.dart';
import 'main_traffic/main_traffic_settings.dart';
import 'main_traffic/main_traffic_visibility.dart';
import 'view_scope_screen.dart';
import 'more_modules_screen.dart' show MorePanel;
import '../widgets/list_kit.dart';
import '../core/widgets/app_sheet.dart';
import 'desktop/desk_widgets.dart';
import '../core/platform/desktop_layout.dart';
import '../core/platform/desk_ui_scale.dart';
import '../core/platform/display_size.dart';
import 'subscribers/widgets/subscriber_card_mode.dart';
import '../core/platform/app_platform.dart';
import 'print_templates/direct_printer_sheet.dart';
import 'print_templates/receipt_printer_sheet.dart';
import '../services/receipt_printer/receipt_printer_prefs.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Basic settings — version, identity, logout. Will grow next iteration.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _name = '';
  final _search = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    AuthStorage.readDisplayName().then((n) {
      if (mounted) setState(() => _name = n ?? '');
    });
    // الصفوف المقفلة تتبع تحديث `/me` (مُنح مفتاحٌ أو سُحب) بلا إعادة فتح.
    PermissionsService.changes.addListener(_onPermsChanged);
    // حالة باسورد إيداع ايرث لنك المحفوظ (صفّ صاحب الحساب أدناه).
    if (_elOwner) ElDepositPassword.load();
    // «المستثنون من الرسائل»: هل الميزة مفتوحةٌ للحساب وكم مستثنى (صفّها في قسم الواتساب) — و«كل الشركات»: قوائم شركاته كلّها
    unawaited(MessageExclusionsState.ensureFresh());
    // «حركة المرور»: المخفيّة لا تُبنى بطاقتها بالرئيسيّة فلا يُعرف حالها إلّا من هنا — وصفّها هو ما يرجّعها
    if (!MergedMode.active.value) unawaited(MainTrafficVisibility.prime());
    // «النسخ الاحتياطيّ إلى Google Drive»: هل البند مفتوحٌ لهذه الصفحة (لكلّ شركةٍ على حدة — لا في «كل الشركات»)
    if (!MergedMode.active.value) unawaited(GdriveBackupApi.loadMe());
    if (MergedMode.active.value) {
      unawaited(MessageExclusionsState.ensureCompanies([for (final c in MergedMode.usable) c.key]));
    }
  }

  /// صاحب حساب ايرث لنك (لا موظّف) — يحفظ باسورد الإيداع ويغيّره ويمسحه.
  bool get _elOwner => ProviderService.isEarthlink && !EmployeeSession.isActive;

  @override
  void dispose() {
    PermissionsService.changes.removeListener(_onPermsChanged);
    _search.dispose();
    super.dispose();
  }

  void _onPermsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.lg),
        ),
        title: Text('settings.logout_title'.tr(),
            style:
                AppType.title(color: AppColors.textHi).copyWith(fontSize: 17)),
        content: Text(
          'settings.logout_body'.tr(),
          style:
              AppType.subtitle(color: AppColors.textMid).copyWith(height: 1.55),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('common.cancel'.tr(),
                style: AppType.button(color: AppColors.textMid)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('common.logout'.tr(),
                style: AppType.button(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // موظّف ايرث لنك: الخروج يُنهي الجلسة على الخادم أيضاً — التوكن يُلتقط
    // هنا والنداء بعد المسح لا قبله (السبب عند [AuthApi.employeeLogout]).
    // قراءة الخزنة قد ترمي (عطل KeyStore) — لا تمنع الخروج المحلّيّ أبداً.
    String? empToken;
    if (EmployeeSession.isActive) {
      try {
        empToken = await AuthStorage.readToken();
      } catch (_) {/* بلا إبلاغ الخادم — الخروج المحلّيّ يتمّ */}
    }
    // 2026-07-14: كل التنظيف عبر SessionManager الموحّد — يضمن أن
    // كل مسار للخروج (logout يدوي، 401 kick، login جديد) يستعمل نفس
    // الروتين ولا ينسى caches جديدة تُضاف لاحقاً.
    await SessionManager.clearAllSessionData();
    // بلا انتظار: لا شيء يُنتظَر منه، والانتظار هنا يترك الواجهة بلا توكن
    // فيطرد أوّلُ تحديثٍ للرئيسيّة الموظّفَ بـ«انتهت الجلسة».
    if (empToken != null) unawaited(AuthApi.employeeLogout(token: empToken));
    // 2026-08-26: امسح مرجع الأصلي — Logout يدوي = "أنا أعرف شنو أعمل"،
    // فلا مبرّر يبقى مرجع للـswitcher الأصلي مخزَّن (سيرتبك أول تبديل
    // بعد login جديد). الحسابات المحفوظة العامّة تبقى كما هي.
    await SavedProfilesStore.clearOriginal();
    if (!mounted) return;
    // موظّف ايرث لنك المباشر لا حساب له ← شاشة دخول الموظّف لا البوّابة.
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => EmployeeSession.routeToEmployeeLogin
            ? const EmployeeLoginScreen()
            : const AccountGateScreen(),
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // Render with our own AppBar that shows a back arrow when this
    // screen was pushed (i.e. not used as a bottom-tab anymore —
    // since 2026-06-10 the gear opens this as a route, not a tab).
    // Navigator.canPop returns true in that pushed context; we use
    // it to switch between the in-page title (when there's no
    // ancestor route) and a back-arrow AppBar (when there is).
    final canPop = Navigator.of(context).canPop();
    // الحاسبة: رأس صفحةٍ كبير، والقائمة بعرض قراءةٍ مريح لا بعرض الشاشة كلّه.
    final desk = DesktopScope.of(context);
    return Scaffold(
      backgroundColor: AppColors.bg,
      // الحاسبة: رأس الصفحة بعرضها كباقي الأقسام، والقائمة تحته في الوسط.
      appBar: desk
          ? deskPageBar(
              context,
              mobile: AppBar(),
              title: 'settings.title'.tr(),
              subtitle: 'desktop.settings_subtitle'.tr(),
            )
          : canPop
          ? AppBar(
              backgroundColor: AppColors.bg,
              elevation: 0,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              foregroundColor: AppColors.textHi,
              // «؟» جنب اسم القسم — «شرح الأقسام» (٢٩ نوفمبر)
              title: HelpTitle(
                'settings.title'.tr(),
                section: HelpSection.settings,
                style: AppType.title(color: AppColors.textHi)
                    .copyWith(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'common.back'.tr(),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            )
          : null,
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: desk ? 920 : double.infinity),
            child: ListView(
          padding: EdgeInsets.fromLTRB(
            Sp.lg,
            canPop && !desk ? Sp.sm : Sp.lg,
            Sp.lg,
            Sp.huge * 2,
          ),
          children: [
            if (!canPop && !desk)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.lg),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: HelpTitle('settings.title'.tr(),
                      section: HelpSection.settings,
                      style: AppType.title(color: AppColors.textHi)
                          .copyWith(fontSize: 22)),
                ),
              ),
            _IdentityCard(name: _name),
            const SizedBox(height: Sp.sm),
            // Pro البند ٤: الحساب والاشتراك (تاريخ الانتهاء، الكود، التواصل) — صفٌّ مطويّ.
            // الموظّف المباشر بلا حسابٍ ولا اشتراك — لا صفّ له (وخروجه منه يقود لدخول الحساب).
            if (!EmployeeSession.isActive) ...[
              const AccountSettingsCard(),
              const SizedBox(height: Sp.lg),
            ],
            // ٣ ديسمبر («التصميم الاحترافي»): بحثٌ بالإعدادات، وثمانية عناوين (خمسةٌ منها بصفٍّ واحد) صارت ستّ لوحاتٍ بصفوف —
            // أيقونة كلّ صفٍّ من المجموعة نفسها (Lucide الأرفع) بلونها الهادئ، والقيمة الحاليّة بطرف الصفّ.
            ListSearchField(
              key: const ValueKey('settings-search'),
              controller: _search,
              hint: 'settings.search_hint'.tr(),
              onChanged: (v) => setState(() => _q = v),
            ),
            const SizedBox(height: Sp.xs),
            _SettingsQuery(
              query: _q.trim(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ١ حسابي: «جهّز حسابك» (٢٩ نوفمبر)، «اسمك في السجلات» (٢٠ نوفمبر)، «نطاق العرض» (settings.edit)
                  ValueListenableBuilder<SetupGuideData?>(
                    valueListenable: SetupGuideState.data,
                    builder: (context, d, _) => ValueListenableBuilder<bool>(
                      valueListenable: SectionHelpState.enabled,
                      builder: (context, help, _) => ValueListenableBuilder<FeatureStoriesReply?>(
                      valueListenable: FeatureStoriesState.reply,
                      builder: (context, stories, _) => ListenableBuilder(
                      listenable: MainTrafficVisibility.changes,
                      builder: (context, _) => _panel(const ValueKey('settings-panel-account'), 'settings.group_account'.tr(), [
                        if (!EmployeeSession.isActive && (d != null || help))
                          (
                            help ? tl('جهّز حسابك وشرح الأقسام') : tl('جهّز حسابك'),
                            _Row(
                              key: const ValueKey('settings-help-center'),
                              icon: LucideIcons.lifeBuoy300,
                              tone: AppTone.success,
                              label: help ? tl('جهّز حسابك وشرح الأقسام') : tl('جهّز حسابك'),
                              trailing: d == null ? null : (d.left == 0 ? tl('اكتمل') : tl('{0} من {1}', [d.done, d.total])),
                              onTap: () => help ? showHelpCenterSheet(context) : showSetupGuideSheet(context),
                            ),
                          ),
                        // «قصص الميزات» (٧ ديسمبر — المالك: «لازم نخلي حريه يكدر يخفيهن»): تطلع بالرئيسيّة أو لا، وإرجاع ما خفاه بعينه
                        if (stories != null && stories.enabled)
                          (
                            tl('قصص الميزات'),
                            _Row(
                              key: const ValueKey('settings-stories'),
                              icon: LucideIcons.lightbulb300,
                              tone: AppTone.brand,
                              label: tl('قصص الميزات'),
                              trailing: stories.hidden
                                  ? tl('مخفيّة')
                                  : (stories.hiddenCount > 0 ? tl('خفيت {0}', [stories.hiddenCount]) : tl('ظاهرة')),
                              onTap: () => showStoriesSettingsSheet(context),
                            ),
                          ),
                        // حين ينفّذ صاحب الصفحة بنفسه تظهر العمليّة بهذا الاسم بدل يوزر الصفحة؛ الموظّف يراه مقفلاً. FTTH القديم بلا.
                        if (!ProviderService.isFtth)
                          (
                            EmployeeSession.isActive ? tl('اسم المدير في السجلات') : tl('اسمك في السجلات'),
                            _Row(
                              key: const ValueKey('settings-log-name'),
                              icon: LucideIcons.userPen300,
                              tone: AppTone.info,
                              label: EmployeeSession.isActive ? tl('اسم المدير في السجلات') : tl('اسمك في السجلات'),
                              locked: EmployeeSession.isActive,
                              onTap: () => showManagerAliasSheet(context),
                            ),
                          ),
                        // «تصميم الرئيسيّة» (١٧ ديسمبر — المالك: «تخليه بالاعدادات هو يسويها»): المدير يصمّم صفحته وموظّفيه، والموظّف لنفسه
                        // حين يسمح مديره — وإلّا يفتح رئيسيّته مقفلةً بسببها (مقفلٌ لا مخفيّ).
                        (
                          tl('تصميم الرئيسيّة'),
                          _Row(
                            key: const ValueKey('settings-dash-design'),
                            icon: LucideIcons.layoutDashboard300,
                            tone: AppTone.neutral,
                            label: tl('تصميم الرئيسيّة'),
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DashboardDesignScreen())),
                          ),
                        ),
                        // «حركة المرور» (٢٦ ديسمبر — المالك: «من اخفي حركه مرور الترفك منين اظهرهن»): تطلع بالرئيسيّة أو لا، ومنها تعود.
                        // «كل الشركات» لا ترسمها فلا صفّ لها.
                        if (MainTrafficVisibility.available && !MergedMode.active.value)
                          (
                            tl('حركة المرور'),
                            _Row(
                              key: const ValueKey('settings-main-traffic'),
                              icon: LucideIcons.activity300,
                              tone: AppTone.info,
                              label: tl('حركة المرور'),
                              trailing: MainTrafficVisibility.shown ? tl('ظاهرة') : tl('مخفيّة'),
                              onTap: () => showMainTrafficSettingsSheet(context),
                            ),
                          ),
                        // «نطاق العرض» — تفضيل عرضٍ يغيّر ما يراه كلّ موظّفي الحساب، فيُقفل بـsettings.edit كنظائره.
                        if (permShown(const ['settings.edit']))
                          (
                            tl('نطاق العرض'),
                            _Row(
                              icon: LucideIcons.eyeOff300,
                              tone: AppTone.neutral,
                              label: tl('نطاق العرض'),
                              locked: !Perms.has('settings.edit'),
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ViewScopeScreen())),
                            ),
                          ),
                      ]),
                    ),
                    ),
                    ),
                  ),
                  // ٢ «التواصل والإشعارات» (٢٠ نوفمبر): صفّ «التواصل» ([buildCommsEntries]) و«إشعاراتي» (settings.edit — مخفيٌّ لموظّف ايرث لنك)
                  ListenableBuilder(
                    listenable: commsListenable(),
                    builder: (context, _) {
                      final comms = buildCommsEntries();
                      return _panel(const ValueKey('settings-comms'), tl('التواصل والإشعارات'), [
                        if (comms.isNotEmpty)
                          (
                            kCommsCardTitle,
                            _Row(
                              key: const ValueKey('settings-comms-row'),
                              icon: LucideIcons.messagesSquare300,
                              tone: AppTone.whatsapp,
                              label: kCommsCardTitle,
                              trailing: tl('القوالب · الجدولة'),
                              locked: comms.every((e) => e.module.isLocked),
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CommsScreen())),
                            ),
                          ),
                        if (permShown(const ['settings.edit']))
                          (
                            kMyAlertsTitle,
                            _Row(
                              key: const ValueKey('settings-my-alerts'),
                              icon: LucideIcons.bell300,
                              tone: AppTone.warning,
                              label: kMyAlertsTitle,
                              trailing: tl('المال · الأجهزة'),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => NotificationsSettingsScreen.mergedPage()),
                              ),
                            ),
                          ),
                      ]);
                    },
                  ),
                  // ٣ البيانات والأجهزة: نسخة Google Drive (٢٣ نوفمبر — لكلّ شركةٍ على حدة)، اعتمادات الأجهزة (settings.edit)، وكلمة مرور
                  // إيداع ايرث لنك (صاحب الحساب وحده — ١٦ أكتوبر)
                  ValueListenableBuilder<GdbMe?>(
                    valueListenable: GdriveBackupApi.me,
                    builder: (context, me, _) => ValueListenableBuilder<ElDepositStatus?>(
                      valueListenable: ElDepositPassword.status,
                      builder: (context, st, _) => _panel(const ValueKey('settings-panel-data'), 'settings.group_data'.tr(), [
                        if (me != null && me.featureEnabled && !MergedMode.active.value)
                          (
                            tl('نسخة إكسل في Google Drive'),
                            KeyedSubtree(
                              key: const ValueKey('settings-drive-backup'),
                              child: _Row(
                                key: const ValueKey('settings-drive-backup-row'),
                                icon: LucideIcons.hardDriveUpload300,
                                tone: AppTone.info,
                                label: tl('نسخة إكسل في Google Drive'),
                                trailing: me.configured ? tl('تلقائيّاً') : tl('قيد التجهيز'),
                                locked: EmployeeSession.isActive,
                                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriveBackupScreen())),
                              ),
                            ),
                          ),
                        if (permShown(const ['settings.edit']))
                          (
                            'settings.device_creds'.tr(),
                            _Row(
                              icon: LucideIcons.router300,
                              tone: AppTone.brand,
                              label: 'settings.device_creds'.tr(),
                              locked: !Perms.has('settings.edit'),
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DeviceDefaultsScreen())),
                            ),
                          ),
                        if (_elOwner)
                          (
                            tl('كلمة مرور الإيداع'),
                            _Row(
                              icon: LucideIcons.keyRound300,
                              tone: AppTone.anomaly,
                              label: tl('كلمة مرور الإيداع'),
                              trailing: st == null ? null : (st.saved ? tl('محفوظ') : tl('غير محفوظ')),
                              onTap: () => showElDepositPasswordSheet(context),
                            ),
                          ),
                      ]),
                    ),
                  ),
                  // ٤ الطباعة: نوع الطابعة (A4 / POS)، «طابعة الوصولات» بالهاتف (٩ نوفمبر)، «الطباعة المباشرة» (الحاسبة)، و«تصميم الوصل»
                  // (١ نوفمبر — المعاينة للكلّ والتعديل بـprint_templates.edit)
                  ListenableBuilder(
                    listenable: Listenable.merge([PrintPrefs.notifier, ReceiptPrinterPrefs.changes, PrintPrefs.printer]),
                    builder: (context, _) {
                      final choice = PrintPrefs.notifier.value;
                      final p = PrintPrefs.printer.value;
                      return _panel(const ValueKey('settings-panel-print'), 'settings.printing'.tr(), [
                        (
                          'settings.default_printer'.tr(),
                          _Row(
                            icon: LucideIcons.printer300,
                            tone: AppTone.neutral,
                            label: 'settings.default_printer'.tr(),
                            trailing: choice == PrintFormatChoice.a4 ? 'A4' : 'POS 80mm',
                            onTap: () => _openPrinterFormatPicker(context),
                          ),
                        ),
                        if (ReceiptPrinterPrefs.supported)
                          (
                            'settings.receipt_printer'.tr(),
                            _Row(
                              icon: LucideIcons.bluetooth300,
                              tone: AppTone.telegram,
                              label: 'settings.receipt_printer'.tr(),
                              trailing: _receiptPrinterTrailing(),
                              onTap: () => showReceiptPrinterSheet(context),
                            ),
                          ),
                        if (PrintPrefs.directSupported)
                          (
                            'printer.direct_title'.tr(),
                            _Row(
                              icon: LucideIcons.zap300,
                              tone: AppTone.warning,
                              label: 'printer.direct_title'.tr(),
                              trailing: p == null ? 'printer.ask'.tr() : (p.name.length > 26 ? '${p.name.substring(0, 25)}…' : p.name),
                              onTap: () => showDirectPrinterSheet(context),
                            ),
                          ),
                        (
                          'settings.print_templates'.tr(),
                          _Row(
                            icon: LucideIcons.receiptText300,
                            tone: AppTone.brand,
                            label: 'settings.print_templates'.tr(),
                            // مفتاحٌ لا يُمنح لموظّف ايرث لنك/فايبر اكس/المُضافة ⇒ بلا قفلٍ هنا (وعدٌ كاذب) — الشاشة تقول «يغيّره صاحب الحساب».
                            lockHint: permShown(const ['print_templates.edit']) && !Perms.has('print_templates.edit'),
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrintTemplatesScreen())),
                          ),
                        ),
                      ]);
                    },
                  ),
                  // ٥ المظهر واللغة: حجم الواجهة (الحاسبة)، المظهر، «نمط التصميم» و«الخطّ» (تصميم V4)، «حجم العرض» (الهاتف)، واللغة
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      ThemeService.notifier,
                      AppLookPref.style,
                      AppLookPref.font,
                      DisplaySizePref.choice,
                      DeskUiScale.choice,
                      SubscriberCardModePref.mode,
                    ]),
                    builder: (context, _) {
                      final mode = ThemeService.notifier.value;
                      final scale = DeskUiScale.choice.value;
                      return _panel(const ValueKey('settings-panel-look'), 'settings.group_look'.tr(), [
                        if (AppPlatform.isDesktop)
                          (
                            'desktop.ui_scale'.tr(),
                            _Row(
                              icon: LucideIcons.zoomIn300,
                              tone: AppTone.neutral,
                              label: 'desktop.ui_scale'.tr(),
                              trailing: scale == null
                                  ? 'desktop.ui_scale_auto'.tr(args: [DeskUiScale.percent(DeskUiScale.auto)])
                                  : DeskUiScale.percent(scale),
                              onTap: () => showDeskUiScaleDialog(context),
                            ),
                          ),
                        (
                          'settings.theme'.tr(),
                          _Row(
                            icon: mode == ThemeMode.dark
                                ? LucideIcons.moon300
                                : mode == ThemeMode.light
                                    ? LucideIcons.sun300
                                    : LucideIcons.sunMoon300,
                            tone: AppTone.anomaly,
                            label: 'settings.theme'.tr(),
                            trailing: _themeLabel(mode),
                            onTap: () => _openThemePicker(context),
                          ),
                        ),
                        (
                          'settings.style'.tr(),
                          _Row(
                            key: const ValueKey('settings-style'),
                            icon: LucideIcons.palette300,
                            tone: AppTone.danger,
                            label: 'settings.style'.tr(),
                            trailing: _styleLabel(AppLookPref.style.value),
                            onTap: () => _openStylePicker(context),
                          ),
                        ),
                        (
                          'settings.font'.tr(),
                          _Row(
                            key: const ValueKey('settings-font'),
                            icon: LucideIcons.type300,
                            tone: AppTone.info,
                            label: 'settings.font'.tr(),
                            trailing: _fontLabel(AppLookPref.font.value),
                            onTap: () => _openFontPicker(context),
                          ),
                        ),
                        if (!AppPlatform.isDesktop)
                          (
                            'settings.display_size'.tr(),
                            _Row(
                              key: const ValueKey('settings-display-size'),
                              icon: LucideIcons.aArrowUp300,
                              tone: AppTone.success,
                              label: 'settings.display_size'.tr(),
                              trailing: _displaySizeLabel(DisplaySizePref.choice.value),
                              onTap: () => _openDisplaySizePicker(context),
                            ),
                          ),
                        // «عرض المشتركين» (مقترح ١٥ ديسمبر): الكارت · متوسط · مختصر — لكلّ جهاز كـ«نمط التصميم».
                        if (!AppPlatform.isDesktop)
                          (
                            tl('عرض المشتركين'),
                            _Row(
                              key: const ValueKey('settings-card-mode'),
                              icon: LucideIcons.layoutList300,
                              tone: AppTone.brand,
                              label: tl('عرض المشتركين'),
                              trailing: _cardModeLabel(SubscriberCardModePref.mode.value),
                              onTap: () => _openCardModePicker(context),
                            ),
                          ),
                        (
                          'settings.language'.tr(),
                          _Row(
                            icon: LucideIcons.languages300,
                            tone: AppTone.telegram,
                            label: 'settings.language'.tr(),
                            trailing: LocaleService.labelFor(context.locale),
                            onTap: () => _openLanguagePicker(context),
                          ),
                        ),
                      ]);
                    },
                  ),
                  // ٦ التطبيق: صلاحيات الهاتف، الإصدار (بلا buildNumber)، والدعم والخصوصيّة لكلّ مستخدم (App Store 1.5 و5.1.1(i))
                  _panel(const ValueKey('settings-panel-app'), 'settings.group_app'.tr(), [
                    (
                      'settings.permissions'.tr(),
                      _Row(
                        icon: LucideIcons.shieldCheck300,
                        tone: AppTone.brand,
                        label: 'settings.permissions'.tr(),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AppPermissionsScreen())),
                      ),
                    ),
                    (
                      'settings.version'.tr(),
                      _Row(
                        icon: LucideIcons.info300,
                        tone: AppTone.neutral,
                        label: 'settings.version'.tr(),
                        trailing: AppVersion.shortVersion,
                      ),
                    ),
                    (
                      'settings.help_support'.tr(),
                      _Row(
                        icon: LucideIcons.headset300,
                        tone: AppTone.success,
                        label: 'settings.help_support'.tr(),
                        onTap: () => openSupportPage(context),
                      ),
                    ),
                    (
                      'settings.privacy_policy'.tr(),
                      _Row(
                        icon: LucideIcons.fileLock300,
                        tone: AppTone.neutral,
                        label: 'settings.privacy_policy'.tr(),
                        onTap: () => openPrivacyPolicy(context),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
            const SizedBox(height: Sp.sm),
            // 2026-08-26: مسح الحسابات المحفوظة على شاشة الدخول (chips).
            // منفصل عن Logout — Logout ينظّف الجلسة ويُبقي الحسابات المحفوظة.
            SizedBox(
              width: double.infinity,
              height: 44,
              child: Material(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(R.md),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: AppColors.surface,
                        title: Text(tl('مسح الحسابات المحفوظة')),
                        content: Text(
                            tl('سيُحذف من هذا الجهاز كلّ ما حُفظ من حسابات (اليوزر وكلمة المرور)، وفتح أيّ شركة بعدها يطلب بياناتها من جديد. متأكّد؟')),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: Text(tl('إلغاء')),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(true),
                            style: TextButton.styleFrom(
                                foregroundColor: AppColors.error),
                            child: Text(tl('حذف')),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await SavedProfilesStore.clearAll();
                      // وكلمات سرّ الشركات على الجهاز + لا استئناف بضغطة لشركةٍ بلا كلمة سرّ — كان النقر على الشركة
                      // بعد المسح يُدخله من الخادم (المالك ٢٥ أكتوبر).
                      await CompanyCredsStore.forgetAll();
                      // الحارسان معاً: `mounted` للحالة، و`context.mounted`
                      // لعنصر الباني المحلّي — قد يموت أحدهما دون الآخر.
                      if (!mounted || !context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(tl('تمّ مسح الحسابات المحفوظة')),
                          backgroundColor: AppColors.brand,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  child: Center(
                    child: Text(
                      tl('مسح الحسابات المحفوظة'),
                      style: AppType.button(color: AppColors.textMid),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: Sp.lg),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: Material(
                color: AppColors.dangerSoftBg,
                borderRadius: BorderRadius.circular(R.md),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _logout,
                  child: Center(
                    child: Text(
                      'common.logout'.tr(),
                      style: AppType.button(color: AppColors.error),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.all(Sp.lg),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.md),
            ),
            alignment: Alignment.center,
            child: Text(
              name.isEmpty ? '?' : name.characters.first,
              style:
                  AppType.title(color: AppColors.brand).copyWith(fontSize: 22),
            ),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? tl('مستخدم') : name,
                  style: AppType.title(color: AppColors.textHi)
                      .copyWith(fontSize: 16),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, Sp.sm, 4, 6),
      child: Text(
        label,
        style: AppType.muted(color: AppColors.textMid).copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

String _displaySizeLabel(DisplaySize s) => switch (s) {
      DisplaySize.normal => 'settings.display_size_normal'.tr(),
      DisplaySize.large => 'settings.display_size_large'.tr(),
      DisplaySize.xlarge => 'settings.display_size_xlarge'.tr(),
    };

String _cardModeLabel(SubscriberCardMode m) => switch (m) {
      SubscriberCardMode.card => tl('الكارت'),
      SubscriberCardMode.medium => tl('متوسط'),
      SubscriberCardMode.compact => tl('مختصر'),
    };

String _cardModeDesc(SubscriberCardMode m) => switch (m) {
      SubscriberCardMode.card => tl('كلّ التفاصيل وأزرار الدين — كما هو اليوم'),
      SubscriberCardMode.medium => tl('الاسم واليوزر والأيّام، والدين إن وُجد — ضعف العدد بالشاشة'),
      SubscriberCardMode.compact => tl('سطرٌ لكلّ مشترك: الاسم والدين والأيّام — أربعة أضعاف'),
    };

void _openCardModePicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => const _CardModePickerSheet(),
  );
}

/// «عرض المشتركين» (مقترح ١٥ ديسمبر): الكارت · متوسط · مختصر — كورقة «نمط التصميم» حرفاً، ومصغّر كلٍّ بألوان النمط الحاليّ.
class _CardModePickerSheet extends StatelessWidget {
  const _CardModePickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PickerHead(
                title: tl('عرض المشتركين'),
                desc: tl('شكل المشترك في قائمة المشتركين — يُحفظ لهذا الجهاز ولا يغيّر أيّ عمليّة'),
              ),
              ValueListenableBuilder<SubscriberCardMode>(
                valueListenable: SubscriberCardModePref.mode,
                builder: (_, current, __) => Column(
                  children: [
                    for (final m in SubscriberCardMode.values) ...[
                      if (m != SubscriberCardMode.card) const SizedBox(height: Sp.xs),
                      _ThemeOptionTile(
                        key: ValueKey('card-mode-${m.name}'),
                        icon: LucideIcons.layoutList300,
                        label: m == SubscriberCardMode.card
                            ? '${_cardModeLabel(m)} (${tl('الافتراضي')})'
                            : _cardModeLabel(m),
                        subtitle: _cardModeDesc(m),
                        selected: current == m,
                        leading: _CardModeThumb(m),
                        onTap: () async {
                          await SubscriberCardModePref.set(m);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// مصغّر «عرض المشتركين»: صفحةٌ صغيرة فيها القائمة بشكل الخيار — كرتان كبيران، أو ثلاثةٌ أقصر، أو لوحةٌ بخمسة أسطر.
class _CardModeThumb extends StatelessWidget {
  const _CardModeThumb(this.mode);

  final SubscriberCardMode mode;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final line = AppColors.borderStrong;
    // زوايا المصغّر بمقاسه (كمصغّر «نمط التصميم»): مربّعٌ ٤–٥ نقاط وكرتٌ ١١–١٧ نقطة
    const dot = 1.5, small = 3.5, big = 4.0;
    Widget bar(double w, [Color? c]) => Container(
          width: w,
          height: 2.5,
          decoration: BoxDecoration(color: c ?? line, borderRadius: BorderRadius.circular(R.pill)),
        );
    Widget sq(double s, Color c) => Container(
          width: s,
          height: s,
          decoration: BoxDecoration(color: c.withValues(alpha: 0.30), borderRadius: BorderRadius.circular(dot)),
        );
    BoxDecoration box(double r) => BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(r),
          border: Border.all(color: AppColors.border, width: 0.8),
        );
    Widget head(Color c, [double s = 5]) => Row(children: [sq(s, c), const SizedBox(width: 3), bar(15, AppColors.brand), const Spacer(), sq(s, c)]);
    final body = switch (mode) {
      SubscriberCardMode.card => Column(
          children: [
            for (final c in [AppColors.success, AppColors.error]) ...[
              if (c == AppColors.error) const SizedBox(height: 3),
              Container(
                height: 17,
                padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 2),
                decoration: box(big),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [head(c), bar(30), bar(22, c.withValues(alpha: 0.45))],
                ),
              ),
            ],
          ],
        ),
      SubscriberCardMode.medium => Column(
          children: [
            for (final c in [AppColors.success, AppColors.warning, AppColors.error]) ...[
              if (c != AppColors.success) const SizedBox(height: 2.5),
              Container(
                height: 11,
                padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 1),
                decoration: box(small),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [head(c, 4), bar(24)],
                ),
              ),
            ],
          ],
        ),
      SubscriberCardMode.compact => Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 3.5),
          decoration: box(big),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final c in [AppColors.success, AppColors.info, AppColors.warning, AppColors.error, AppColors.success])
                Row(children: [sq(3.5, c), const SizedBox(width: 3), bar(17), const Spacer(), bar(6, c.withValues(alpha: 0.7))]),
            ],
          ),
        ),
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.sm),
      child: Container(
        width: 64,
        height: 46,
        color: AppColors.bgSolid,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: body,
      ),
    );
  }
}

String _styleLabel(AppStyle s) => switch (s) {
      AppStyle.classic => 'settings.style_classic'.tr(),
      AppStyle.glass => 'settings.style_glass'.tr(),
      AppStyle.modern => 'settings.style_modern'.tr(),
    };

String _styleDesc(AppStyle s) => switch (s) {
      AppStyle.classic => 'settings.style_classic_desc'.tr(),
      AppStyle.glass => 'settings.style_glass_desc'.tr(),
      AppStyle.modern => 'settings.style_modern_desc'.tr(),
    };

String _fontLabel(AppFont f) => switch (f) {
      AppFont.ibmPlex => 'settings.font_ibm_plex'.tr(),
      AppFont.cairo => 'settings.font_cairo'.tr(),
      AppFont.tajawal => 'settings.font_tajawal'.tr(),
      AppFont.almarai => 'settings.font_almarai'.tr(),
      AppFont.notoKufi => 'settings.font_noto_kufi'.tr(),
      AppFont.alexandria => 'settings.font_alexandria'.tr(),
    };

String _fontDesc(AppFont f) => switch (f) {
      AppFont.ibmPlex => 'settings.font_ibm_plex_desc'.tr(),
      AppFont.cairo => 'settings.font_cairo_desc'.tr(),
      AppFont.tajawal => 'settings.font_tajawal_desc'.tr(),
      AppFont.almarai => 'settings.font_almarai_desc'.tr(),
      AppFont.notoKufi => 'settings.font_noto_kufi_desc'.tr(),
      AppFont.alexandria => 'settings.font_alexandria_desc'.tr(),
    };

void _openStylePicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => const _StylePickerSheet(),
  );
}

void _openFontPicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => const _FontPickerSheet(),
  );
}

void _openDisplaySizePicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => const _DisplaySizePickerSheet(),
  );
}

void _openThemePicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: false,
    builder: (_) => const _ThemePickerSheet(),
  );
}

/// ما يظهر بجانب «طابعة الوصولات»: النافذة، أو اسم طابعة البلوتوث، أو طابعة الجهاز.
String _receiptPrinterTrailing() {
  final mode = ReceiptPrinterPrefs.mode.value;
  if (!ReceiptPrinterPrefs.enabled) return 'receipt_printer.mode_system'.tr();
  if (mode == ReceiptPrinterMode.builtin) return 'receipt_printer.mode_builtin_short'.tr();
  final name = ReceiptPrinterPrefs.device.value?.name ?? '';
  return name.length > 22 ? '${name.substring(0, 21)}…' : name;
}

void _openPrinterFormatPicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: false,
    builder: (_) => const _PrinterFormatPickerSheet(),
  );
}

/// النص المعروض على السطر الرئيسي بجانب "المظهر" — يترجم حسب اللغة
/// الحالية بدل ThemeService.labelFor الثابت العربي.
String _themeLabel(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.light:
      return 'settings.theme_light'.tr();
    case ThemeMode.dark:
      return 'settings.theme_dark'.tr();
    case ThemeMode.system:
      return 'settings.theme_system'.tr();
  }
}

void _openLanguagePicker(BuildContext ctx) {
  showAppSheet<void>(
    barrierColor: AppColors.scrim,
    context: ctx,
    backgroundColor: Colors.transparent,
    isScrollControlled: false,
    builder: (_) => const _LanguagePickerSheet(),
  );
}

class _LanguagePickerSheet extends StatelessWidget {
  const _LanguagePickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final current = context.locale;
    return Material(
      // سطح الشيت ونصف قطره من الطقم — الفرق ليلاً بنيوي.
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: H.grabber,
                  decoration: BoxDecoration(
                    color: AppColors.grabber,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                ),
              ),
              const SizedBox(height: Sp.md),
              Text(
                'settings.language'.tr(),
                textAlign: TextAlign.center,
                style: AppType.title(color: AppColors.textHi)
                    .copyWith(fontSize: 17),
              ),
              const SizedBox(height: 4),
              Text(
                'settings.language_hint'.tr(),
                textAlign: TextAlign.center,
                style: AppType.subtitle(color: AppColors.textMid)
                    .copyWith(fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: Sp.lg),
              _ThemeOptionTile(
                icon: Icons.language_rounded,
                label: 'settings.language_arabic'.tr(),
                subtitle: tl('العربية · RTL'),
                selected: current.languageCode == 'ar',
                onTap: () async {
                  await LocaleService.setLocale(context, LocaleService.arabic);
                  if (context.mounted) Navigator.of(context).pop();
                },
              ),
              const SizedBox(height: Sp.xs),
              _ThemeOptionTile(
                icon: Icons.language_rounded,
                label: 'settings.language_english'.tr(),
                subtitle: 'English · LTR',
                selected: current.languageCode == 'en',
                onTap: () async {
                  await LocaleService.setLocale(context, LocaleService.english);
                  if (context.mounted) Navigator.of(context).pop();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «حجم العرض»: عادي · كبير · كبير جداً — وبجانب كلٍّ نسبته على هذه الشاشة. الاختيار يُطبَّق فوراً على التطبيق كلّه (والورقة معه).
class _DisplaySizePickerSheet extends StatelessWidget {
  const _DisplaySizePickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // الشاشة الحقيقيّة (لا المقاس داخل التكبير): النسب تُحسب منها
    final view = View.of(context);
    final screen = view.physicalSize / view.devicePixelRatio;
    final narrow = DisplaySizePref.maxFor(screen) <= 1.0;
    String pct(DisplaySize s) => DisplaySizePref.percent(DisplaySizePref.scaleFor(s, screen));
    return Material(
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: H.grabber,
                  decoration: BoxDecoration(
                    color: AppColors.grabber,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                ),
              ),
              const SizedBox(height: Sp.md),
              Text(
                'settings.display_size'.tr(),
                textAlign: TextAlign.center,
                style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 17),
              ),
              const SizedBox(height: 4),
              Text(
                'settings.display_size_desc'.tr(),
                textAlign: TextAlign.center,
                style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: Sp.lg),
              ValueListenableBuilder<DisplaySize>(
                valueListenable: DisplaySizePref.choice,
                builder: (_, current, __) => Column(
                  children: [
                    for (final s in DisplaySize.values) ...[
                      if (s != DisplaySize.normal) const SizedBox(height: Sp.xs),
                      _ThemeOptionTile(
                        key: ValueKey('display-size-${s.name}'),
                        icon: switch (s) {
                          DisplaySize.normal => Icons.text_fields_rounded,
                          DisplaySize.large => Icons.format_size_rounded,
                          DisplaySize.xlarge => Icons.zoom_in_rounded,
                        },
                        label: _displaySizeLabel(s),
                        subtitle: switch (s) {
                          DisplaySize.normal => 'settings.display_size_normal_desc'.tr(),
                          DisplaySize.large => 'settings.display_size_large_desc'.tr(args: [pct(s)]),
                          DisplaySize.xlarge => 'settings.display_size_xlarge_desc'.tr(args: [pct(s)]),
                        },
                        selected: current == s,
                        onTap: () async {
                          await DisplaySizePref.set(s);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              if (narrow) ...[
                const SizedBox(height: Sp.md),
                Text(
                  'settings.display_size_narrow'.tr(),
                  key: const ValueKey('display-size-narrow'),
                  textAlign: TextAlign.center,
                  style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// رأس ورقة الاختيار — كرأس «حجم العرض» حرفاً: المقبض ثمّ العنوان ثمّ سطر الشرح.
class _PickerHead extends StatelessWidget {
  const _PickerHead({required this.title, required this.desc});

  final String title;
  final String desc;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 42,
            height: H.grabber,
            decoration: BoxDecoration(
              color: AppColors.grabber,
              borderRadius: BorderRadius.circular(R.pill),
            ),
          ),
        ),
        const SizedBox(height: Sp.md),
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 17),
        ),
        const SizedBox(height: 4),
        Text(
          desc,
          textAlign: TextAlign.center,
          style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
        ),
        const SizedBox(height: Sp.lg),
      ],
    );
  }
}

/// «نمط التصميم»: أساسي · زجاجي · مودرن. ما لم يكتمل بعد ([AppLookPref.ready]) ظاهرٌ بمكانه باهتاً بكلمة «قريباً» ولا يُختار.
class _StylePickerSheet extends StatelessWidget {
  const _StylePickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PickerHead(title: 'settings.style'.tr(), desc: 'settings.style_desc'.tr()),
              ValueListenableBuilder<AppStyle>(
                valueListenable: AppLookPref.style,
                builder: (_, current, __) => Column(
                  children: [
                    for (final s in AppStyle.values) ...[
                      if (s != AppStyle.classic) const SizedBox(height: Sp.xs),
                      Opacity(
                        opacity: AppLookPref.ready.contains(s) ? 1 : 0.55,
                        child: _ThemeOptionTile(
                          key: ValueKey('style-${s.name}'),
                          icon: switch (s) {
                            AppStyle.classic => Icons.dashboard_rounded,
                            AppStyle.glass => Icons.blur_on_rounded,
                            AppStyle.modern => Icons.auto_awesome_rounded,
                          },
                          label: _styleLabel(s),
                          subtitle: AppLookPref.ready.contains(s)
                              ? _styleDesc(s)
                              : '${_styleDesc(s)} — ${'settings.style_soon'.tr()}',
                          selected: current == s,
                          leading: _StyleThumb(s),
                          onTap: () async {
                            if (!AppLookPref.ready.contains(s)) return;
                            await AppLookPref.setStyle(s);
                            if (context.mounted) Navigator.of(context).pop();
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// مصغّر النمط (١ ديسمبر): صفحته وكرته وحبّة العلامة **برموز النمط نفسه** ([AppColors.peek]) — الشفق والكرت الزجاجيّ بحافّته،
/// الكرت الأبيض بلا حدٍّ بظلّه، أو الكرت بحدّه الرفيع — فيرى الوكيل الشكل قبل أن يختار، بالفاتح أو الداكن كما هو الآن.
class _StyleThumb extends StatelessWidget {
  const _StyleThumb(this.style);

  final AppStyle style;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = AppColors.peek(
      style,
      () => (
        bg: AppColors.bgSolid,
        blobs: Look.glass ? Look.blobs : const <(Color, Alignment, double)>[],
        fill: Look.glass ? null : AppColors.card,
        gradient: Look.glass ? Look.contentFill : null,
        rim: Look.glass ? Look.contentRim.hi : (Look.modern ? null : AppColors.border),
        shadow: Look.thumbShadow,
        line: AppColors.borderStrong,
        brand: AppColors.brand,
      ),
    );
    final r = switch (style) { AppStyle.classic => 5.0, AppStyle.glass => 7.0, AppStyle.modern => 8.0 };
    Widget bar(double w, Color c) => Container(
          width: w,
          height: 3,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(R.pill)),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.sm),
      child: SizedBox(
        width: 64,
        height: 46,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: p.bg)),
            for (final (c, at, radius) in p.blobs)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(center: at, radius: radius, colors: [c, c.withValues(alpha: 0)]),
                  ),
                ),
              ),
            Positioned(
              left: 7,
              right: 7,
              top: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: p.fill,
                  gradient: p.gradient,
                  borderRadius: BorderRadius.circular(r),
                  border: p.rim == null ? null : Border.all(color: p.rim!, width: 0.8),
                  boxShadow: p.shadow,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [bar(18, p.brand), bar(30, p.line), bar(20, p.line)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// «الخطّ»: ستّة خطوط، كلٌّ يُعرض **بخطّه هو** (اسمه وشرحه وعيّنة أرقام) — يرى الوكيل الشكل قبل أن يختار. الاختيار يُطبَّق فوراً على
/// التطبيق كلّه (والورقة معه).
class _FontPickerSheet extends StatelessWidget {
  const _FontPickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PickerHead(title: 'settings.font'.tr(), desc: 'settings.font_desc'.tr()),
              ValueListenableBuilder<AppFont>(
                valueListenable: AppLookPref.font,
                builder: (_, current, __) => Column(
                  children: [
                    for (final f in AppFont.values) ...[
                      if (f != AppFont.ibmPlex) const SizedBox(height: Sp.xs),
                      _FontOptionTile(
                        key: ValueKey('font-${f.name}'),
                        font: f,
                        selected: current == f,
                        onTap: () async {
                          await AppLookPref.setFont(f);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// صفّ خطٍّ واحد بخطّه: «أب» بمربّعٍ ملوّن، الاسم والشرح، وعيّنة أرقامٍ كما تظهر بالمبالغ. النصوص تلتفّ ولا تُقصّ (320 × 1.2).
class _FontOptionTile extends StatelessWidget {
  const _FontOptionTile({super.key, required this.font, required this.selected, required this.onTap});

  final AppFont font;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    TextStyle own(TextStyle s) => s.copyWith(fontFamily: font.family);
    return Material(
      color: selected ? AppColors.brandSoftBg : AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
          decoration: BoxDecoration(
            border: Border.all(color: selected ? AppColors.brand : Colors.transparent, width: 1.4),
            borderRadius: BorderRadius.circular(R.md),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: (selected ? AppColors.brand : AppColors.textMid).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(R.sm),
                ),
                alignment: Alignment.center,
                child: Text(
                  tl('أب'),
                  style: own(AppType.label(color: selected ? AppColors.brand : AppColors.textMid))
                      .copyWith(fontSize: 16, fontWeight: FontWeight.w700, height: 1.2),
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _fontLabel(font),
                      style: own(AppType.label(color: AppColors.textHi)).copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _fontDesc(font),
                      style: own(AppType.muted(color: AppColors.textMid)).copyWith(fontSize: 11.5),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'settings.font_sample'.tr(),
                      style: own(AppType.label(color: AppColors.textHi)).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? AppColors.brand : AppColors.textLow,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePickerSheet extends StatelessWidget {
  const _ThemePickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      // سطح الشيت ونصف قطره من الطقم — الفرق ليلاً بنيوي.
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: H.grabber,
                  decoration: BoxDecoration(
                    color: AppColors.grabber,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                ),
              ),
              const SizedBox(height: Sp.md),
              Text(
                'settings.theme'.tr(),
                textAlign: TextAlign.center,
                style: AppType.title(color: AppColors.textHi)
                    .copyWith(fontSize: 17),
              ),
              const SizedBox(height: 4),
              Text(
                'settings.theme_desc'.tr(),
                textAlign: TextAlign.center,
                style: AppType.subtitle(color: AppColors.textMid)
                    .copyWith(fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: Sp.lg),
              ValueListenableBuilder<ThemeMode>(
                valueListenable: ThemeService.notifier,
                builder: (_, current, __) => Column(
                  children: [
                    _ThemeOptionTile(
                      icon: Icons.brightness_auto_rounded,
                      label: 'settings.theme_system'.tr(),
                      subtitle: 'settings.theme_system_desc'.tr(),
                      selected: current == ThemeMode.system,
                      onTap: () async {
                        await ThemeService.setMode(ThemeMode.system);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                    const SizedBox(height: Sp.xs),
                    _ThemeOptionTile(
                      icon: Icons.light_mode_rounded,
                      label: 'settings.theme_light'.tr(),
                      subtitle: 'settings.theme_light_desc'.tr(),
                      selected: current == ThemeMode.light,
                      onTap: () async {
                        await ThemeService.setMode(ThemeMode.light);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                    const SizedBox(height: Sp.xs),
                    _ThemeOptionTile(
                      icon: Icons.dark_mode_rounded,
                      label: 'settings.theme_dark'.tr(),
                      subtitle: 'settings.theme_dark_desc'.tr(),
                      selected: current == ThemeMode.dark,
                      onTap: () async {
                        await ThemeService.setMode(ThemeMode.dark);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrinterFormatPickerSheet extends StatelessWidget {
  const _PrinterFormatPickerSheet();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      // سطح الشيت ونصف قطره من الطقم — الفرق ليلاً بنيوي.
      color: AppColors.surfaceSheet,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(R.sheet)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: H.grabber,
                  decoration: BoxDecoration(
                    color: AppColors.grabber,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                ),
              ),
              const SizedBox(height: Sp.md),
              Text(
                'settings.default_printer'.tr(),
                textAlign: TextAlign.center,
                style: AppType.title(color: AppColors.textHi)
                    .copyWith(fontSize: 17),
              ),
              const SizedBox(height: 4),
              Text(
                'settings.default_printer_desc'.tr(),
                textAlign: TextAlign.center,
                style: AppType.subtitle(color: AppColors.textMid)
                    .copyWith(fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: Sp.lg),
              ValueListenableBuilder<PrintFormatChoice>(
                valueListenable: PrintPrefs.notifier,
                builder: (_, current, __) => Column(
                  children: [
                    _ThemeOptionTile(
                      icon: Icons.receipt_outlined,
                      label: 'settings.printer_pos'.tr(),
                      subtitle: 'settings.printer_pos_desc'.tr(),
                      selected: current == PrintFormatChoice.pos,
                      onTap: () async {
                        await PrintPrefs.setFormat(PrintFormatChoice.pos);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                    const SizedBox(height: Sp.xs),
                    _ThemeOptionTile(
                      icon: Icons.description_outlined,
                      label: 'settings.printer_a4'.tr(),
                      subtitle: 'settings.printer_a4_desc'.tr(),
                      selected: current == PrintFormatChoice.a4,
                      onTap: () async {
                        await PrintPrefs.setFormat(PrintFormatChoice.a4);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.leading,
  });
  final IconData icon;

  /// بدل مربّع الأيقونة (مصغّر النمط بورقة «نمط التصميم»).
  final Widget? leading;
  final String label;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: selected ? AppColors.brandSoftBg : AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: Sp.lg,
            vertical: Sp.md,
          ),
          decoration: BoxDecoration(
            border: Border.all(
              color: selected ? AppColors.brand : Colors.transparent,
              width: 1.4,
            ),
            borderRadius: BorderRadius.circular(R.md),
          ),
          child: Row(
            children: [
              leading ??
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: (selected ? AppColors.brand : AppColors.textMid)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(R.sm),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      icon,
                      size: 18,
                      color: selected ? AppColors.brand : AppColors.textMid,
                    ),
                  ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: AppType.label(color: AppColors.textHi)
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppType.muted(color: AppColors.textMid)
                          .copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: selected ? AppColors.brand : AppColors.textLow,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    this.trailing,
    this.onTap,
    this.locked = false,
    this.lockHint = false,
    this.tone = AppTone.brand,
  });
  final IconData icon;

  /// لون أيقونته الهادئ (مربّعٌ فاتح ورمزٌ بلونه) داخل لوحات الإعدادات — ٣ ديسمبر.
  final AppTone tone;
  final String label;
  final String? trailing;

  /// يُفتح ([onTap]) وبجانبه قفلٌ صغير: الشاشة للعرض وتعديلها مقفل (تصميم الوصل).
  final bool lockHint;

  /// When non-null the row becomes an InkWell — section entries
  /// (واتساب / طباعة / مظهر / إلخ) use this; the about-version row
  /// leaves it null so it reads as a static info card.
  final VoidCallback? onTap;

  /// بلا مفتاح الصفّ: يبقى بمكانه خافتاً بقفلٍ مكان السهم، ونقره رسالة
  /// القفل — [onTap] لا يُستدعى فلا تُفتح شاشةٌ يرفضها الخادم.
  final bool locked;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_SetPanelScope.inPanel(context)) return _panelRow(context);
    if (locked) return _buildLocked(context);
    final card = Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.symmetric(
        horizontal: Sp.lg,
        vertical: Sp.md,
      ),
      child: Row(
        children: [
          Icon(icon, color: AppColors.textMid, size: 20),
          const SizedBox(width: Sp.md),
          Expanded(
            // سطران لا «…» (قاعدة المالك: لا نصّ يُقصّ) — «بيانات دخول ONU / Ubiquiti / TP-Link» على ٣٢٠ بخطٍّ ×١٫٢ كان يُقصّ؛
            // وحيث يتّسع سطرٌ واحد فلا تغيير.
            child: Text(
              label,
              style: AppType.label(color: AppColors.textHi),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (trailing != null) ...[
            Text(trailing!,
                style: AppType.muted(color: AppColors.textLow)
                    .copyWith(fontSize: 12.5)),
            const SizedBox(width: 6),
          ],
          if (lockHint) ...[
            const PermLockIcon(size: 14),
            const SizedBox(width: Sp.xs),
          ],
          if (onTap != null)
            Icon(Icons.chevron_left_rounded,
                color: AppColors.textLow, size: 20),
        ],
      ),
    );
    if (onTap == null) return card;
    // الزاوية من سلّم النمط نفسه كزخرفة الصفّ (وإلّا قصّ Material حافّته الأنعم)، ولمسة الضغط في «زجاجي»/«مودرن».
    return LookPress(
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
          child: card,
        ),
      ),
    );
  }

  /// صفٌّ داخل لوحة إعدادات (٣ ديسمبر — «التصميم الاحترافي»): أيقونته بلونه الهادئ، اسمه (سطران لا «…»)، والقيمة الحاليّة بطرفه؛
  /// المقفل خافتٌ بقفلٍ مكان السهم ونقره رسالة القفل.
  Widget _panelRow(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: locked ? LockedStyle.box : tone.softBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Icon(icon, size: 18, color: locked ? LockedStyle.glyph : tone.fill),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.label(color: locked ? LockedStyle.title : AppColors.textHi).copyWith(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          if (!locked && trailing != null) ...[
            const SizedBox(width: Sp.sm),
            Flexible(
              child: Text(trailing!, textAlign: TextAlign.end, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
            ),
          ],
          if (lockHint) ...[
            const SizedBox(width: 6),
            const PermLockIcon(size: 14),
          ],
          const SizedBox(width: Sp.xs),
          if (locked)
            const SizedBox(width: 20, child: Center(child: PermLockIcon()))
          else if (onTap != null)
            Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
        ],
      ),
    );
    if (locked) {
      return Semantics(
        button: true,
        label: 'locked.a11y'.tr(args: [label]),
        excludeSemantics: true,
        child: InkWell(onTap: () => showNoPermission(context), child: row),
      );
    }
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }

  /// الصفّ المقفل — الإطار والحشوة والمقاس كالحيّ، والألوان من
  /// [LockedStyle]، و[PermLockIcon] مكان السهم.
  Widget _buildLocked(BuildContext context) {
    return Semantics(
      button: true,
      label: 'locked.a11y'.tr(args: [label]),
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(R.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showNoPermission(context),
          borderRadius: BorderRadius.circular(R.md),
          child: Container(
            decoration: Look.decor(BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.border),
            )),
            padding: const EdgeInsets.symmetric(
              horizontal: Sp.lg,
              vertical: Sp.md,
            ),
            child: Row(
              children: [
                Icon(icon, color: LockedStyle.glyph, size: 20),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Text(
                    label,
                    style: AppType.label(color: LockedStyle.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // بعرض السهم (20) لا بعرض القفل (16): يقع القفل على محور
                // أسهم الصفوف المفتوحة تحته لا منزاحاً عنها.
                const SizedBox(
                  width: 20,
                  child: Center(child: PermLockIcon()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// لوحة إعدادات أو لا شيء: لوحةٌ بلا صفوف لا تُرسم (ولا يبقى مفتاحها — اختباراتٌ تسأل عن غيابه).
Widget _panel(Key key, String title, List<(String, Widget)> items) =>
    items.isEmpty ? const SizedBox.shrink() : _SetPanel(key: key, title: title, items: items);

/// لوحة إعدادات (٣ ديسمبر): عنوانها فوقها وصفوفها بفواصل داخل كرتٍ واحد ([MorePanel] — شكل «قوائم أخرى»)؛ يُخفى منها ما لا
/// يطابق البحث، وتُخفى كلّها إن لم يبقَ صفّ.
class _SetPanel extends StatelessWidget {
  const _SetPanel({super.key, required this.title, required this.items});
  final String title;

  /// (اسم الصفّ للبحث، الصفّ).
  final List<(String, Widget)> items;

  @override
  Widget build(BuildContext context) {
    final q = _SettingsQuery.of(context);
    final shown = [for (final (label, row) in items) if (q.isEmpty || _settingsMatch(label, q)) row];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(title),
        _SetPanelScope(child: MorePanel(rows: shown)),
        const SizedBox(height: Sp.md),
      ],
    );
  }
}

/// كلمة البحث بالإعدادات لمن تحتها.
class _SettingsQuery extends InheritedWidget {
  const _SettingsQuery({required this.query, required super.child});
  final String query;

  static String of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SettingsQuery>()?.query ?? '';

  @override
  bool updateShouldNotify(_SettingsQuery oldWidget) => oldWidget.query != query;
}

/// علامة «داخل لوحة إعدادات» لـ[_Row] — يرسم نفسه صفّاً لا بطاقة.
class _SetPanelScope extends InheritedWidget {
  const _SetPanelScope({required super.child});

  static bool inPanel(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SetPanelScope>() != null;

  @override
  bool updateShouldNotify(_SetPanelScope oldWidget) => false;
}

/// البحث بالاسم بلا فرقٍ بين أ/إ/آ/ا ولا ة/ه ولا ى/ي، ولا حالة الحروف اللاتينيّة.
bool _settingsMatch(String label, String q) {
  String n(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'[\u064B-\u0652\u0640]'), '');
  return n(label).contains(n(q));
}
