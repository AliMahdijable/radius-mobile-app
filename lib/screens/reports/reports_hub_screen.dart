import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';


import '../../api/balance_reports_api.dart';
import '../../api/debt_cutoff_api.dart';
import '../../api/deleted_debts_api.dart';
import '../../core/widgets/desk_pressable.dart';
import '../../core/widgets/permission_locked.dart';
import '../../services/permissions_service.dart';
import '../../services/provider_limits.dart';
import '../../services/provider_service.dart';
import '../../services/merged_mode.dart';
import '../../models/merged_company.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'balance_reports_screen.dart';
import 'debt_cutoff_screen.dart';
import 'deleted_debts_screen.dart';
import '../../widgets/merged_company_strip.dart';
import '../desktop/desk_widgets.dart';
import '../app_modules.dart' show AppModule, AppModuleGroup;
import '../more_modules_screen.dart' show MorePanel;
import '../../core/platform/desktop_layout.dart';
import 'v2/activations_report_v2_screen.dart';
import 'v2/activity_log_v2_screen.dart';
import 'v2/el_reports_v2.dart';
import 'v2/manager_debts_v2_screen.dart';
import 'v2/package_dist_v2_screen.dart';
import 'v2/sessions_v2_screen.dart';
import 'v2/finance_report_v2_screen.dart';
import '../setup/section_help.dart';
import '../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة hub للتقارير — 7 كروت تنقل لكل تقرير منفصل.
/// تستبدل reports_screen.dart placeholder "تأتي قريباً".
///
/// كل كرت مرتبط بـperm حسب catalog الـbackend:
///   reports.financial / reports.activations / reports.daily_activations
///   reports.manager_debts / reports.account_statement
///   reports.sessions / reports.activity_log
///
/// 2026-09-13: المصروفات خرجت من هنا إلى «قوائم أخرى» وحدها — كانت
/// مكرّرةً في الشاشتين. وهي إدارةٌ لا تقرير (تُنشئ وتُعدّل وتحذف)،
/// فموضعها مع الوحدات لا مع التقارير التي تُقرأ فقط.
/// ManagerDebts يحوّل لصفحةٍ موجودة. AccountStatement يفتح من تفاصيل المشترك
/// لاحقاً، حالياً لا tile مستقل (مرتبط بمشترك واحد).
///
/// بلاغ 2026-10-14: الكرت بلا مفتاحه **يبقى بمكانه مقفلاً** (خافت + قفل،
/// والنقر رسالة لا تنقّل) بدل أن يختفي — إلّا مفتاحاً لا يُمنح لهذا الدور
/// ([permShown]: ديون المدراء عند موظّف ايرث لنك) فيبقى مخفيّاً.
///
/// ٢٣ أكتوبر: «ديون المشتركين المحذوفين» تظهر حين تُفعَّل للحساب وحده
/// ([DeletedDebtsHubSummary] — كبطاقة الويب)، وتُعاد قراءتها بعد الرجوع منها.
class ReportsHubScreen extends StatefulWidget {
  const ReportsHubScreen({super.key});

  @override
  State<ReportsHubScreen> createState() => _ReportsHubScreenState();
}

class _ReportsHubScreenState extends State<ReportsHubScreen> {
  DeletedDebtsPage? _deletedDebts;

  /// «تقارير الأرصدة» (١٥ نوفمبر): هل فُتحت لصفحة الجلسة ومن أنا فيها — null: لم يُعرف بعد أو تعذّر (لا كرت).
  /// يبدأ بآخر جوابٍ لهذه الجلسة فيظهر الكرت من أوّل إطار في الفتح الثاني (لا يقفز ما تحته تحت الإصبع).
  BalanceMe? _balance = BalanceReportsState.last;

  /// «إيقاف المدينين» (٢٩ نوفمبر): الكرت حين تُفتح الميزة للصفحة (`/api/v2/debt-cutoff/me`) — لا في «كل الشركات» (القسم لا يُوجَّه
  /// لشركةٍ بعينها هناك)، ويبدأ بآخر جوابٍ لهذه الجلسة كـ«تقارير الأرصدة».
  DcMe? _dc = DebtCutoffState.last;

  @override
  void initState() {
    super.initState();
    _loadDeletedDebts();
    _loadBalance();
    _loadDc();
  }

  Future<void> _loadDc() async {
    final me = await DebtCutoffState.refresh();
    if (mounted) setState(() => _dc = me);
  }

  Future<void> _loadBalance() async {
    final me = await BalanceReportsState.refresh();
    if (mounted) setState(() => _balance = me);
  }

  /// «كل الشركات» وفيها شركة ساس أو ايرث لنك صالحة — ديون مدرائها تُقرأ من هنا مهما كانت المفتوحة (ايرث لنك منذ ٢٣ نوفمبر:
  /// حساباتها التابعة). «كل الصفحات» للموظّف (٩ نوفمبر): صفحةٌ يملك فيها reports.manager_debts بخريطتها (بلا خريطة ⇒ كما كان).
  bool get _mergedSas =>
      MergedMode.active.value &&
      MergedMode.usable.any((c) =>
          (c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink) &&
          (MergedMode.pagePerm(c.key, 'reports.manager_debts') ?? true));

  /// «كل الشركات» وفيها شركةٌ تُقرأ ديون محذوفيها (ساس، ايرث لنك، المُضافة).
  bool get _mergedDd =>
      MergedMode.active.value &&
      Perms.has('deleted_debts.view') &&
      MergedMode.usable.any((c) =>
          (c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit) &&
          (MergedMode.pagePerm(c.key, 'deleted_debts.view') ?? true));

  /// «تقارير الأرصدة» في «كل الشركات» (١٦ نوفمبر — المالك: «اي ضيفها بالتطبيق»): الكرت حين في الحساب شركةٌ يخدمها القسم (ساس،
  /// ايرث لنك، المُضافة) — والقسم يعرض شركة الشريط بمكانه ([BalanceReportsScreen.mergedPage]) ويسأل الخادم عنها.
  bool get _mergedBal =>
      MergedMode.active.value &&
      MergedMode.usable.any((c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit);

  /// «إيقاف المدينين» في «كل الشركات» (١٧ ديسمبر): الكرت حين في الحساب شركةٌ يخدمها القسم (ساس، ايرث لنك، المُضافة) — والقسم
  /// يعرض شركة الشريط بمكانه ([DebtCutoffScreen.mergedPage]) ويسأل الخادم عنها (مطفأةٌ لها ⇒ صفحتها تقول ذلك).
  bool get _mergedDc => _mergedBal;

  Future<void> _loadDeletedDebts() async {
    final p = await DeletedDebtsHubSummary.fetch(previous: _deletedDebts);
    if (mounted) setState(() => _deletedDebts = p);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListenableBuilder(
      listenable: Listenable.merge([
        PermissionsService.changes,
        ProviderService.changes,
        MergedMode.active,
      ]),
      builder: (context, _) {
        // ٢٤ أكتوبر (المالك: «التقارير لونها ليش هيج أسود وأبيض — اهتمّ بالتصميم»): مجموعاتٌ بعناوين، ولكلّ عائلةٍ
        // لونها الدلاليّ ثابتاً في الهاتف والحاسبة — المال أخضر والدين كهرمانيّ والمحذوف أحمر، التفعيلات بلون العلامة
        // واليوميّة أزرق، الجلسات أزرق والسجلّ بنفسجيّ. اللون مع الأيقونة والعنوان، لا وحده.
        final money = <Widget>[
          if (permShown(const ['reports.financial']))
            _ReportCard(
              locked: !Perms.has('reports.financial'),
              icon: LucideIcons.wallet300,
              color: AppColors.success,
              merged: true,
              title: 'reports.financial'.tr(),
              subtitle: 'reports.financial_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const FinanceReportV2Screen()),
              ),
            ),
          // «توزيع الباقات والأرباح» (#٥، ٢٥ أكتوبر): بمفتاحه «توزيع الباقات» (الخادم يفرضه)، SAS4 وايرث لنك — لا
          // تقرير باقاتٍ للوطنيّ.
          if (permShown(const ['reports.packages']) && !ProviderService.isFtth)
            _ReportCard(
              locked: !Perms.has('reports.packages'),
              // ليست أيقونة «حسب الباقة» (تقرير ايرث لنك) — بطاقتان متجاورتان لموزّعها لا تتشابهان.
              icon: LucideIcons.chartPie300,
              color: AppColors.success,
              merged: true,
              title: 'reports.packages'.tr(),
              subtitle: 'reports.packages_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PackageDistV2Screen()),
              ),
            ),
          // ⚠️ **المصروفات ليست هنا**، وإنّما في «قوائم أخرى» وحدها.
          // كانت في الشاشتين بنفس الأيقونة والعنوان والوجهة — مدخلان
          // إلى صفحةٍ واحدة يجعلان المستخدم يظنّهما شيئين مختلفين
          // ويظلّ يبحث عن الفرق. (حُذفت من هنا بطلب صاحب المشروع.)
          // «كل الشركات» (٨ نوفمبر): ديون مدراء كلّ شركات الساس — تظهر ولو كانت المفتوحة بلا مدراء فرعيّين بنوعها (ايرث لنك/المُضافة)
          // «تقارير الأرصدة»: الكرت حين تُفتح الميزة للحساب. والموظّف (٢٠ نوفمبر) يفتحه بمفتاح «تقارير الأرصدة — عرض» (`can_view`
          // من الخادم — لا المحصور بمديرٍ فرعيّ)، وبلاه يراه مقفلاً بمكانه. وفي «كل الشركات» (١٦ نوفمبر): لشركة الشريط بمكانها بغلاف قسمها.
          if ((_balance?.featureEnabled == true && !MergedMode.active.value) || _mergedBal)
            _ReportCard(
              key: const ValueKey('report-balances'),
              locked: !MergedMode.active.value && (_balance?.isEmployee ?? false) && !(_balance?.canView ?? false),
              icon: LucideIcons.walletCards300,
              color: AppColors.success,
              merged: true,
              title: tl('تقارير الأرصدة'),
              subtitle: tl('لكلّ شحن: المحصَّل والمتبقّي وربحك'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => MergedMode.active.value ? BalanceReportsScreen.mergedPage() : const BalanceReportsScreen()),
              ),
            ),
          // «كل الشركات» (١٧ ديسمبر — المالك: «حتى تعممها»): لشركة الشريط بمكانها بغلاف قسمها (تخدم الساس وايرث لنك والمُضافة)
          if ((_dc?.featureEnabled == true && !MergedMode.active.value) || _mergedDc)
            _ReportCard(
              key: const ValueKey('report-debt-cutoff'),
              icon: LucideIcons.powerOff300,
              color: AppColors.error,
              merged: true,
              title: DebtCutoffScreen.title,
              subtitle: tl('يُوقف المدين إن لم يسدّد خلال مهلته — بموافقتك'),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MergedMode.active.value ? DebtCutoffScreen.mergedPage() : const DebtCutoffScreen()));
                _loadDc();
              },
            ),
          if (permShown(const ['reports.manager_debts']) &&
              (!providerHidesAction('reports.manager_debts') || _mergedSas))
            _ReportCard(
              locked: !Perms.has('reports.manager_debts') && !_mergedSas,
              icon: LucideIcons.users300,
              color: AppColors.warning,
              merged: true,
              title: 'reports.manager_debts'.tr(),
              subtitle: 'reports.manager_debts_hint'.tr(),
              // على الشكل الموحّد (٢٢ نوفمبر — «اكمل كلشي»).
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ManagerDebtsV2Screen()),
              ),
            ),
          // «كل الشركات» (٨ نوفمبر): ديون محذوفي كلّ الشركات — العنوان الفرعيّ عامّ (عدد المفتوحة وحدها يضلّل)
          if (_deletedDebts != null || _mergedDd)
            _ReportCard(
              merged: true,
              icon: LucideIcons.userX300,
              color: AppColors.error,
              title: 'reports.deleted_debts'.tr(),
              subtitle: MergedMode.active.value || _deletedDebts == null
                  ? 'reports.deleted_debts_hint'.tr()
                  : DeletedDebtsHubSummary.subtitle(_deletedDebts!),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const DeletedDebtsScreen()),
                );
                _loadDeletedDebts();
              },
            ),
        ];
        // «التفعيلات» و«التفعيلات اليوميّة» تقريرٌ واحد على الشكل الموحّد (٢٢ نوفمبر — المالك: «ادمج التفعيلات واليوميّة»):
        // «اليوم» فترةٌ فيه، ومن يملك «اليوميّة» وحدها يراه لليوم وحده.
        final dailyShown = permShown(const ['reports.daily_activations']) && !providerHidesAction('reports.daily_activations');
        final dailyHas = Perms.has('reports.daily_activations') && !providerHidesAction('reports.daily_activations');
        final activations = <Widget>[
          if (permShown(const ['reports.activations']) || dailyShown)
            _ReportCard(
              locked: !Perms.has('reports.activations') && !dailyHas,
              icon: LucideIcons.zap300,
              color: AppColors.brand,
              merged: true,
              title: 'reports.activations'.tr(),
              subtitle: Perms.has('reports.activations') || !dailyHas ? 'reports.activations_hint'.tr() : 'reports.daily_activations_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ActivationsReportV2Screen()),
              ),
            ),
        ];
        final activity = <Widget>[
          if (permShown(const ['reports.sessions']) && !providerHidesAction('reports.sessions'))
            _ReportCard(
              locked: !Perms.has('reports.sessions'),
              icon: LucideIcons.activity300,
              color: AppColors.info,
              merged: true,
              title: 'reports.sessions'.tr(),
              subtitle: 'reports.sessions_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SessionsV2Screen()),
              ),
            ),
          if (permShown(const ['reports.activity_log']))
            _ReportCard(
              locked: !Perms.has('reports.activity_log'),
              icon: LucideIcons.history300,
              color: AppColors.anomaly,
              merged: true,
              title: 'reports.activity_log'.tr(),
              subtitle: 'reports.activity_log_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ActivityLogV2Screen()),
              ),
            ),
        ];
        // ── ايرث لنك (البند ٤) — تقاريرُ خاصّةٌ تُقرأ فقط، لموزِّعي
        // EarthLink وحدهم. الحجب من `ProviderService.isEarthlink` (مصدره
        // /api/auth/me) لا صلاحيّة ساس، فالقائمة تستمع لـ`ProviderService.changes`.
        // وكلٌّ منها بمفتاح الخادم الذي يفرضه (كانت بلا حجبٍ فيفتحها الموظّف
        // ثمّ يردّ الخادم 403): التجريبي والباقات ← activations، والسجلّ
        // ← activity_log.
        final earthlink = <Widget>[
          // ايرث لنك وحدها — ولو بـ«كل الشركات» (٨ نوفمبر — المالك: «هذا القسم مافهمته شو ولاشركه يظهر بيها الباقات»: كان
          // يظهر وصفحتا ساس مفتوحة، فشاراتها كلّها «ليست ايرث لنك»). «توزيع الباقات والأرباح» يجمع باقات كلّ الشركات.
          if (ProviderService.isEarthlink) ...[
            _ReportCard(
              merged: true,
              locked: !Perms.has('reports.activations'),
              icon: LucideIcons.flaskConical300,
              color: AppColors.info,
              title: 'el.test_usage_title'.tr(),
              subtitle: 'el.test_usage_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ElTestUsageV2Screen()),
              ),
            ),
            // «سجلّ ايرث لنك» أُلغي (٣ نوفمبر — المالك: «سجل ايرث لنك هذا الغي»): كان يُظهر عنوان خادمنا لكلّ وكيل.
            _ReportCard(
              merged: true,
              locked: !Perms.has('reports.activations'),
              icon: LucideIcons.package300,
              color: AppColors.brand,
              title: 'el.by_package_title'.tr(),
              subtitle: 'el.by_package_hint'.tr(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ElByPackageV2Screen()),
              ),
            ),
          ],
        ];
        final groups = [
          (label: 'reports.group_money'.tr(), color: AppColors.success, tiles: money),
          (label: 'reports.group_activations'.tr(), color: AppColors.brand, tiles: activations),
          (label: 'reports.group_activity'.tr(), color: AppColors.info, tiles: activity),
          (label: 'reports.group_earthlink'.tr(), color: AppColors.anomaly, tiles: earthlink),
        ].where((g) => g.tiles.isNotEmpty).toList();
        final phoneGroups = <ReportGroup>[
          (label: 'reports.group_money'.tr(), color: AppColors.success, tiles: money),
          if (activations.isNotEmpty && activity.isNotEmpty)
            (label: 'reports.group_act_activity'.tr(), color: AppColors.brand, tiles: [...activations, ...activity])
          else ...[
            (label: 'reports.group_activations'.tr(), color: AppColors.brand, tiles: activations),
            (label: 'reports.group_activity'.tr(), color: AppColors.info, tiles: activity),
          ],
          (label: 'reports.group_earthlink'.tr(), color: AppColors.anomaly, tiles: earthlink),
        ].where((g) => g.tiles.isNotEmpty).toList();
        final desk = DesktopScope.of(context);

        return Scaffold(
          backgroundColor: AppColors.bg,
          appBar: deskPageBar(
            context,
            mobile: AppBar(
              backgroundColor: AppColors.appBar,
              elevation: 0,
              scrolledUnderElevation: 0,
              // «؟» جنب اسم القسم — «شرح الأقسام» (٢٩ نوفمبر)
              title: HelpTitle(
                'reports.title'.tr(),
                section: HelpSection.reports,
                style:
                    AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
              ),
              iconTheme: IconThemeData(color: AppColors.textHi),
            ),
            title: 'reports.title'.tr(),
          ),
          body: SafeArea(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  Sp.lg, desk ? Sp.xs : Sp.lg, Sp.lg, Sp.huge),
              children: [
                // «كل الشركات»: الماليّ لكل الشركات، والبقيّة للشركة المفتوحة — تُسمّى
                const MergedOpenCompanyNote(
                  textKey: 'merged.reports_note',
                  padding: EdgeInsets.only(bottom: Sp.md),
                ),
                if (groups.isEmpty)
                  _emptyState()
                else if (desk)
                  // الحاسبة: شبكةٌ واحدة تُملأ صفّاً صفّاً ([ReportGroupsDesk]) — لا عمودٌ لكلّ عائلة (عمود «المال والديون» بستّ
                  // بطاقاتٍ وبجانبه عمودان بواحدةٍ واثنتين وفراغٌ تحتهما — صورة المالك ٢٩ نوفمبر).
                  ReportGroupsDesk(groups: groups)
                else
                  // ٣ ديسمبر («التصميم الاحترافي»): كلّ عائلةٍ لوحةٌ بصفوف كـ«قوائم أخرى» ([_ReportPanel])، و«التفعيلات» مع «الجلسات
                  // والنشاط» لوحةٌ واحدة حين تجتمعان (لوحةٌ ببطاقةٍ وحيدة فارغةٌ بالعين).
                  for (var g = 0; g < phoneGroups.length; g++) ...[
                    if (g > 0) const SizedBox(height: Sp.lg),
                    _GroupLabel(text: phoneGroups[g].label, color: phoneGroups[g].color),
                    const SizedBox(height: Sp.sm),
                    _ReportPanel(tiles: phoneGroups[g].tiles),
                  ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.only(top: Sp.huge),
      child: Center(
        child: Column(
          children: [
            Icon(LucideIcons.lock300, size: 36, color: AppColors.textLow),
            const SizedBox(height: 10),
            Text(
              'reports.empty_perms'.tr(),
              style: AppType.label(color: AppColors.textMid),
            ),
            const SizedBox(height: 4),
            Text(
              'reports.empty_perms_hint'.tr(),
              style: AppType.muted().copyWith(fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// عنوان مجموعةٍ بنقطة لونها — يقسم الصفحة لعائلاتٍ تُقرأ بنظرة (المال، التفعيلات، النشاط).
class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: Sp.sm),
        Text(
          text,
          style: AppType.label(color: AppColors.textMid)
              .copyWith(fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

/// عائلة تقارير بعنوانها ولونها وبطاقاتها (المال والديون، التفعيلات، الجلسات والنشاط، ايرث لنك).
typedef ReportGroup = ({String label, Color color, List<Widget> tiles});

/// «التقارير» على الحاسبة (٢٩ نوفمبر — المالك على صورتها: «صلح هاي التقارير هيج تظهر»). كانت كلّ عائلةٍ عموداً، فصار عمود «المال
/// والديون» ستّ بطاقاتٍ طويلاً، وبجانبه عمودا «التفعيلات» (بطاقة) و«الجلسات والنشاط» (بطاقتان) وفراغٌ تحتهما.
///
/// الآن شبكةٌ واحدة (٣ أعمدة ثمّ ٢ ثمّ عمود بحسب العرض، كـ[DeskGrid]) تُملأ صفّاً صفّاً بترتيب العائلات ([pack]): العائلة التي تبلغ
/// عدد الأعمدة تأخذ صفوفاً كاملة تحت عنوانها، والأصغر تتجاور في صفٍّ واحد، كلٌّ بعرض بطاقاتها وعنوانها فوقها. بطاقات الصفّ الواحد
/// بطول أطولها (سطرا وصفٍ لا يرفعان بطاقةً وحدها)، وحوافّ الأعمدة واحدةٌ في الصفحة كلّها.
class ReportGroupsDesk extends StatelessWidget {
  const ReportGroupsDesk({super.key, required this.groups});

  final List<ReportGroup> groups;

  static const minTileWidth = 280.0;
  static const maxColumns = 3;
  static const gap = Sp.lg;

  /// عدد الأعمدة لعرض [width] (كـ[DeskGrid]).
  static int columnsFor(double width) => ((width + gap) / (minTileWidth + gap)).floor().clamp(1, maxColumns);

  /// صفوف الصفحة: أرقام العائلات في كلّ صفّ — عائلةٌ وحدها حين تبلغ [cols] (بطاقاتها صفوفٌ كاملة)، أو عائلاتٌ متجاورة مجموع
  /// بطاقاتها ≤ [cols]. الترتيب كما هو (لا تُقدَّم عائلةٌ على أخرى لتملأ فراغاً)، والعائلة بلا بطاقات لا صفّ لها.
  @visibleForTesting
  static List<List<int>> pack(List<int> counts, int cols) {
    final rows = <List<int>>[];
    var cur = <int>[];
    var used = 0;
    void flush() {
      if (cur.isNotEmpty) rows.add(cur);
      cur = <int>[];
      used = 0;
    }

    for (var i = 0; i < counts.length; i++) {
      final k = counts[i];
      if (k <= 0) continue;
      if (k >= cols) {
        flush();
        rows.add([i]);
        continue;
      }
      if (used + k > cols) flush();
      cur.add(i);
      used += k;
    }
    flush();
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = columnsFor(c.maxWidth);
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      double span(int k) => w * k + gap * (k - 1);
      Widget label(ReportGroup g) => _GroupLabel(text: g.label, color: g.color);
      // بطاقاتٌ متجاورة: عمودٌ لكلٍّ، وبطول أطولها
      Widget tiles(List<Widget> list) => IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                SizedBox(width: w, child: list[i]),
              ],
            ]),
          );
      final out = <Widget>[];
      for (final row in pack([for (final g in groups) g.tiles.length], cols)) {
        if (out.isNotEmpty) out.add(const SizedBox(height: Sp.xl));
        final first = groups[row.first];
        if (row.length == 1 && first.tiles.length >= cols) {
          out
            ..add(label(first))
            ..add(const SizedBox(height: Sp.md));
          for (var i = 0; i < first.tiles.length; i += cols) {
            if (i > 0) out.add(const SizedBox(height: Sp.md));
            out.add(tiles(first.tiles.sublist(i, math.min(i + cols, first.tiles.length))));
          }
          continue;
        }
        out.add(IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = 0; j < row.length; j++) ...[
              if (j > 0) const SizedBox(width: gap),
              SizedBox(
                width: span(groups[row[j]].tiles.length),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  label(groups[row[j]]),
                  const SizedBox(height: Sp.md),
                  Expanded(child: tiles(groups[row[j]].tiles)),
                ]),
              ),
            ],
          ]),
        ));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
    });
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    super.key,
    this.locked = false,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.merged = false,
  });
  final IconData icon;

  /// «كل الشركات»: التقرير يجمع الشركات — علامة الطبقات بجانب اسمه (كعلامة سطر الشركة المفتوحة أعلى الصفحة)، والبطاقة لا تكبر.
  final bool merged;

  /// لون عائلة التقرير (الدلاليّ من اللوحة): شريط البطاقة، صندوق الأيقونة، والإطار والظلّ عند المرور.
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// بلا صلاحيّة: المقاس نفسه، ألوان [LockedStyle] (يُهمل [color])، والقفل
  /// مكان السهم، والنقر رسالةٌ لا تنقّل — فلا يُفتح تقريرٌ يردّه الخادم 403.
  final bool locked;

  void _open(BuildContext context) {
    if (locked) {
      showNoPermission(context);
      return;
    }
    HapticFeedback.selectionClick();
    onTap();
  }

  /// خلفيّة صندوق الأيقونة: اللون نفسه ممزوجاً بسطح البطاقة (أصمد من الشفافيّة تحت الظلّ، وأقوى قليلاً ليلاً).
  Color get _soft =>
      Color.alphaBlend(color.withValues(alpha: AppColors.isDark ? 0.22 : 0.14), AppColors.surface);

  Widget _iconBox(double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: locked ? LockedStyle.box : _soft,
          borderRadius: BorderRadius.circular(R.md),
        ),
        child: Icon(icon, color: locked ? LockedStyle.glyph : color, size: size * 0.46),
      );

  Widget _texts(bool desk) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Flexible(
              // يصغر ولا يُبتر ولا يطيل الكرت (V4: «التفعيلات والتمدي…» بالخطوط العريضة)؛ وما يتّسع كما كان.
              child: FitLine(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.label(color: locked ? LockedStyle.title : AppColors.textHi)
                      .copyWith(fontSize: desk ? 16 : 14, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            if (merged && MergedMode.active.value) ...[
              const SizedBox(width: 6),
              Icon(Icons.layers_rounded, key: const ValueKey('report-merged-mark'), size: desk ? 16 : 14, color: AppColors.brand),
            ],
          ]),
          SizedBox(height: desk ? 4 : 2),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.muted(color: locked ? LockedStyle.subtitle : AppColors.textMid)
                .copyWith(fontSize: desk ? 13 : 11.5, height: 1.45),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final card = DesktopScope.of(context) ? _desk(context) : (_ReportPanelScope.inPanel(context) ? _row(context) : _phone(context));
    if (!locked) return card;
    return Semantics(
      button: true,
      label: 'locked.a11y'.tr(args: [title]),
      excludeSemantics: true,
      child: card,
    );
  }

  /// الحاسبة: بطاقةٌ بشريط لونها أعلاها، وعند المرور ترتفع قليلاً بإطارٍ وظلٍّ بلونها ويمتلئ سهمها — والكيبورد
  /// يصلها (Tab ثمّ Enter) بحلقة تركيز.
  Widget _desk(BuildContext context) {
    final radius = BorderRadius.circular(R.card);
    return DeskPressable(
      radius: radius,
      semanticLabel: locked ? null : title,
      onTap: () => _open(context),
      builder: (context, hover) {
        final live = hover && !locked;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(0, live ? -2 : 0, 0),
          decoration: DeskCard.decoration(hover: live, accent: color),
          child: ClipRRect(
            borderRadius: radius,
            // بطاقةٌ مُدّت لطول جارتها في الصفّ ([ReportGroupsDesk]): محتواها بوسطها لا أعلاها
            child: Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  top: 0,
                  child: Container(height: 3, color: locked ? LockedStyle.box : color),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.xl + 3, Sp.xl, Sp.xl),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 64),
                    child: Row(
                      children: [
                        _iconBox(52),
                        const SizedBox(width: Sp.lg),
                        Expanded(child: _texts(true)),
                        const SizedBox(width: Sp.md),
                        if (locked)
                          const PermLockIcon()
                        else
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: live ? _soft : AppColors.surfaceSunken,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(tlChevronFwd,
                                size: 18, color: live ? color : AppColors.textMid),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// صفٌّ داخل لوحة العائلة (٣ ديسمبر — «التصميم الاحترافي»): أيقونته بلونه الهادئ، اسمه، وسطر حالٍ حيّ إن كان شرحه رقماً
  /// («3 مشترك — IQD 105,000» للديون المحذوفة) — والوصف الثابت لصفحته.
  Widget _row(BuildContext context) {
    final live = !locked && RegExp(r'[0-9٠-٩]').hasMatch(subtitle) ? subtitle.replaceAll('IQD ', 'IQD\u00A0') : null;
    return InkWell(
      onTap: () => _open(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 11),
        child: Row(
          children: [
            _iconBox(34),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        title,
                        style: AppType.label(color: locked ? LockedStyle.title : AppColors.textHi)
                            .copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (merged && MergedMode.active.value) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.layers_rounded, key: const ValueKey('report-merged-mark'), size: 14, color: AppColors.brand),
                    ],
                  ]),
                  if (live != null) ...[
                    const SizedBox(height: 1),
                    Text(live, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Sp.xs),
            if (locked) const PermLockIcon() else Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
          ],
        ),
      ),
    );
  }

  /// الهاتف: صفٌّ بشريط لونه على حافّته وصندوق أيقونةٍ ملوّن.
  Widget _phone(BuildContext context) {
    final radius = BorderRadius.circular(R.lg);
    return Material(
      color: AppColors.surface,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(context),
        borderRadius: radius,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: AppColors.border),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: locked ? LockedStyle.box : color),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.md),
                    child: Row(
                      children: [
                        _iconBox(44),
                        const SizedBox(width: Sp.md),
                        Expanded(child: _texts(false)),
                        const SizedBox(width: Sp.sm),
                        if (locked)
                          const PermLockIcon()
                        else
                          Icon(tlChevronFwd, color: color, size: 18),
                      ],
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

/// بنود «التقارير» للبحث من «قوائم أخرى» (٣ ديسمبر — المالك: «البحث … مفروض يبحث حتى بالاقسام الفرعي»): ما يقرّر ظهوره الصلاحيّات
/// والمزوّد وحدهما، فيُفتح من نتيجة البحث مباشرةً. «تقارير الأرصدة» و«إيقاف المدينين» و«الديون المحذوفة» تُقرأ مفاتيحها من الخادم داخل
/// المركز — يصلها البحث بعنوان «التقارير». ⚠️ الشروط هنا كبطاقات [ReportsHubScreen] — غيّرهما معاً.
List<AppModule> reportSearchModules() {
  final dailyShown = permShown(const ['reports.daily_activations']) && !providerHidesAction('reports.daily_activations');
  final dailyHas = Perms.has('reports.daily_activations') && !providerHidesAction('reports.daily_activations');
  AppModule r(String id, IconData icon, AppTone tone, String title, String hint, bool locked, Widget Function() page) => AppModule(
      id: id, group: AppModuleGroup.finance, icon: icon, tone: tone, title: title, subtitle: hint, locked: locked, page: page);
  return [
    if (permShown(const ['reports.financial']))
      r('r_financial', LucideIcons.wallet300, AppTone.success, 'reports.financial'.tr(), 'reports.financial_hint'.tr(),
          !Perms.has('reports.financial'), () => const FinanceReportV2Screen()),
    if (permShown(const ['reports.packages']) && !ProviderService.isFtth)
      r('r_packages', LucideIcons.chartPie300, AppTone.success, 'reports.packages'.tr(), 'reports.packages_hint'.tr(),
          !Perms.has('reports.packages'), () => const PackageDistV2Screen()),
    if (permShown(const ['reports.manager_debts']) && !providerHidesAction('reports.manager_debts'))
      r('r_manager_debts', LucideIcons.users300, AppTone.warning, 'reports.manager_debts'.tr(), 'reports.manager_debts_hint'.tr(),
          !Perms.has('reports.manager_debts'), () => const ManagerDebtsV2Screen()),
    if (permShown(const ['reports.activations']) || dailyShown)
      r('r_activations', LucideIcons.zap300, AppTone.brand, 'reports.activations'.tr(), 'reports.activations_hint'.tr(),
          !Perms.has('reports.activations') && !dailyHas, () => const ActivationsReportV2Screen()),
    if (permShown(const ['reports.sessions']) && !providerHidesAction('reports.sessions'))
      r('r_sessions', LucideIcons.activity300, AppTone.info, 'reports.sessions'.tr(), 'reports.sessions_hint'.tr(),
          !Perms.has('reports.sessions'), () => const SessionsV2Screen()),
    if (permShown(const ['reports.activity_log']))
      r('r_activity_log', LucideIcons.history300, AppTone.anomaly, 'reports.activity_log'.tr(), 'reports.activity_log_hint'.tr(),
          !Perms.has('reports.activity_log'), () => const ActivityLogV2Screen()),
    if (ProviderService.isEarthlink) ...[
      r('r_el_test', LucideIcons.flaskConical300, AppTone.info, 'el.test_usage_title'.tr(), 'el.test_usage_hint'.tr(),
          !Perms.has('reports.activations'), () => const ElTestUsageV2Screen()),
      r('r_el_pkg', LucideIcons.package300, AppTone.brand, 'el.by_package_title'.tr(), 'el.by_package_hint'.tr(),
          !Perms.has('reports.activations'), () => const ElByPackageV2Screen()),
    ],
  ];
}

/// لوحة عائلة تقارير على الهاتف: بطاقاتها صفوفٌ بفواصل داخل كرتٍ واحد ([MorePanel] — شكل «قوائم أخرى» نفسه).
class _ReportPanel extends StatelessWidget {
  const _ReportPanel({required this.tiles});
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => _ReportPanelScope(child: MorePanel(rows: tiles));
}

/// علامة «داخل لوحة العائلة» لـ[_ReportCard] — يرسم نفسه صفّاً لا بطاقة.
class _ReportPanelScope extends InheritedWidget {
  const _ReportPanelScope({required super.child});

  static bool inPanel(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ReportPanelScope>() != null;

  @override
  bool updateShouldNotify(_ReportPanelScope oldWidget) => false;
}
