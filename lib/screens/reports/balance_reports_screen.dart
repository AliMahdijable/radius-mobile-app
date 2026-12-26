import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/balance_reports_api.dart';
import '../../core/platform/desktop_layout.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/format.dart';
import '../../core/util/order_rules.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../../api/merged_dashboard_api.dart';
import 'balance_companies_card.dart';
import 'balance_period_screen.dart';
import 'balance_search_view.dart';
import 'v2/report_kit.dart';
import 'v2/report_prefs.dart';
import '../../core/widgets/money_text.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تقارير الأرصدة» (١٥ نوفمبر — المالك: «في قسم التقارير نفتح قسم خاص… تقارير الأرصدة» + «اهتم بالتصميم وعرض التفاصيل بوضع
/// الويب والتطبيق»): فترةٌ لكلّ شحنة رصيد — «هذا ربحك، هذا الإجمالي اللي طبّلك، هذا اللي معوز حتى يوصل للسقف»، «تسوية الرصيد»،
/// ثمّ الإغلاق، وما يتسدّد من ديون الفترة بعد إغلاقها ربح. كلّ رقمٍ من الخادم، والكتابة تعيد اللوحة محدَّثةً فلا يُعرض رقمٌ قديم.
///
/// «الفترة التالية تُفتح عند الإغلاق» (١٦ نوفمبر مساءً — المالك: «من يسوي غلق فترة تنفتح فترة بدون سعر مفتوحة… وعليها تنبيه»):
/// الفترة بلا مبلغ تُعرض بتنبيهها وزرّ «كتابة مبلغ الشحن» — محصَّلها حقيقيّ، والمتبقّي والربح «—» حتى يُكتب المبلغ؛ وزرّ «شحن جديد»
/// يصير «كتابة مبلغ الشحن» ما دامت موجودة. والمغلقة التي صار في التي بعدها حركة بلا «إلغاء الإغلاق» وبمكانه سببه.

AppTone balanceToneOf(BalanceTone t) => switch (t) {
      BalanceTone.success => AppTone.success,
      BalanceTone.warning => AppTone.warning,
      BalanceTone.danger => AppTone.danger,
      BalanceTone.brand => AppTone.brand,
      BalanceTone.neutral => AppTone.neutral,
    };

AppTone balanceStateTone(BalanceState s) => switch (s) {
      BalanceState.running => AppTone.brand,
      BalanceState.waiting => AppTone.warning,
      BalanceState.closed => AppTone.neutral,
    };

/// لون الفترة بلغة التقارير الموحّدة (أيقونة الكرت وحدّه): الجارية بلون العلامة، بانتظار الإغلاق كهرمانيّ، المغلقة هادئة.
RpTone balanceStateRpTone(BalanceState s) => switch (s) {
      BalanceState.running => RpTone.brand,
      BalanceState.waiting => RpTone.debt,
      BalanceState.closed => RpTone.neutral,
    };

/// نغمة الحركة في التقارير الموحّدة من نغمتها في التطبيق.
RpTone balanceRpTone(AppTone t) => switch (t) {
      AppTone.success => RpTone.money,
      AppTone.warning => RpTone.debt,
      AppTone.danger => RpTone.loss,
      AppTone.brand => RpTone.brand,
      _ => RpTone.neutral,
    };

/// كرتٌ بشكل التقارير الموحّدة ([RpCard]: سطحٌ بحدٍّ وظلٍّ هادئ) بسطح Material — لما يحمل لمسةً (InkWell) أو زرّاً بداخله.
class BalanceTapCard extends StatelessWidget {
  const BalanceTapCard({super.key, required this.child, this.tint});
  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final radius = BorderRadius.circular(R.lg);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: AppColors.isDark ? Sh.deskRestDark : Sh.deskRest),
      child: Material(
        color: AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: tint?.withValues(alpha: 0.35) ?? AppColors.border)),
        child: child,
      ),
    );
  }
}

/// لوحة القسم بين الشاشتين (القائمة وتفاصيل الفترة): ما يكتبه أحدهما يراه الآخر فوراً.
///
/// «كل الشركات» (١٦ نوفمبر — المالك: «اي ضيفها بالتطبيق»): [companyKey] شركة الشريط لحظة فتح القسم (null = المفتوحة) — كلّ قراءةٍ
/// وكتابةٍ في الشاشتين وشيتاتهما بها صراحةً، و[canWrite] بما يقوله الخادم لها (`routed_writes`) — حتى يصل الجواب لا زرّ كتابة.
class BalanceReportsController extends ChangeNotifier {
  BalanceReportsController({this.companyKey})
      : _employee = PermissionsService.isEmployee,
        canWrite = companyKey == null && !PermissionsService.isEmployee;

  final String? companyKey;

  /// موظّف الصفحة (٢٠ نوفمبر — المالك: «صلاحيه تقارير الارصيده تكدر تسوي صلاحيه للموظفين هم»): يقرأ القسم بمفتاح «العرض»،
  /// ويكتب بمفتاح «التسجيل» معه — بجواب الخادم (`can_manage`)، وحتى يصل لا زرّ كتابة.
  final bool _employee;

  /// أزرار الكتابة (شحن، تعديل، حذف، تسوية، إغلاق): للمدير في الصفحة المفتوحة دائماً؛ غيرها بجواب الخادم
  /// (`routed_writes` للشركة المختارة في «كل الشركات»، و`can_manage` للموظّف).
  bool canWrite;

  /// الموظّف بلا مفتاح «التسجيل»: القسم له للعرض — سطرٌ يقول لماذا ([employeeReadOnlyText]).
  bool employeeReadOnly = false;

  static String get employeeReadOnlyText => tl('للعرض — تسجيل الشحن والتسوية والإغلاق يحتاج صلاحيّة «تقارير الأرصدة — تسجيل الشحن والتسوية والإغلاق» من مدير الصفحة.');

  BalanceOverview? data;
  String? error;
  bool loading = true;

  /// رصيد الوكيل الآن عند شركته، أو null إن لم يُعرف.
  double? live;

  /// يزيد مع كلّ لوحةٍ جديدة — قوائم الحركات تعيد قراءتها.
  int version = 0;
  bool _disposed = false;

  BalancePeriod? get current => (data?.periods.isNotEmpty ?? false) ? data!.periods.first : null;

  Future<void> load() async {
    final key = companyKey;
    final meF = key == null && !_employee ? null : BalanceReportsApi.me(companyKey: key);
    final r = await BalanceReportsApi.overview(companyKey: key);
    if (meF != null) {
      final me = await meF;
      if (_disposed) return;
      final routedOk = key == null || me?.routedWrites == true;
      final empOk = !_employee || me?.canManage == true;
      canWrite = routedOk && empOk;
      employeeReadOnly = _employee && me != null && !me.canManage;
    }
    if (_disposed) return;
    loading = false;
    if (r.ok) {
      apply(r.data!);
      // الرصيد يُسأل حين تكون الفترة جاريةً وحدها (لنقول «رصيدك خلص» بعلم)
      if (current?.state == BalanceState.running) {
        final b = await BalanceReportsApi.liveBalance(companyKey: key);
        if (_disposed) return;
        live = b;
        notifyListeners();
      }
    } else {
      error = r.message ?? tl('تعذّر تحميل تقارير الأرصدة');
      notifyListeners();
    }
  }

  void apply(BalanceOverview o) {
    data = o;
    error = null;
    loading = false;
    version++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class BalanceReportsScreen extends StatefulWidget {
  const BalanceReportsScreen({super.key, this.focusPeriodId, this.askClose = false});

  static String get title => tl('تقارير الأرصدة');

  /// من إشعار «الفترة جاهزة للإغلاق» (١٩ ديسمبر — المالك: «يدزلي اشعار مباشرة ويكلي هل تحب غلق الفترة؟»): حين تصل اللوحة تُفتح
  /// تفاصيل هذه الفترة، و[askClose] يسأل فوقها «إغلاق الفترة؟» بحالها الآن ([BalancePeriodScreen.askClose]).
  final int? focusPeriodId;
  final bool askClose;

  /// «كل الشركات»: تقارير الشركة المختارة في الشريط بمكانها — قراءتها وكتابتها موجَّهة لها صراحةً (الخادم c41c8de:
  /// balance-reports-* · balance-period-* · balance-adjustment-*؛ الكتابة خلف balance_routed). المشروع الوطنيّ وفايبر اكس من صفحتهما.
  static Widget mergedPage() => MergedSection(
        prefixes: const ['/api/v2/balance-reports'],
        lockTitle: title,
        serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit,
        servesNote: tl('تقارير الأرصدة لهذه الشركة من صفحتها — افتحها وحدها من «شركاتي».'),
        child: const BalanceReportsScreen(),
      );

  @override
  State<BalanceReportsScreen> createState() => _BalanceReportsScreenState();
}

class _BalanceReportsScreenState extends State<BalanceReportsScreen> {
  late final BalanceReportsController _c;
  bool _started = false;

  /// الأقسام الفرعيّة (المالك ٢٢ نوفمبر: «الأقسام الفرعيّة خلّيها مقفولة»): الفترات السابقة هي التقرير نفسه فتُفتح، و«خارج حساب
  /// الشحن» فرعيّ مطويّ — وما فتحه الوكيل أو طواه يُتذكّر.
  final _folds = RpFolds('balances', const {'periods': true});

  /// «رتّب حسب» فوق «الفترات السابقة» (المالك ١٦ ديسمبر: «تصاعدي أو تنازلي، أعلى فترة أقل فترة، أقرب وأبعد فترة») — آخر ما اختاره
  /// الوكيل يُحفظ على هذا الجهاز ويرجع؛ وقبل قراءته (أوّل إطار) الأحدث أوّلاً كما كانت.
  OrderValue _olderOrder = balancePeriodDefaultOrder;

  /// شركة القسم تُقرأ مرّةً لحظة فتحه — القسم يُبنى من جديد لكلّ شركةٍ يختارها الشريط ([MergedSection]).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _c = BalanceReportsController(companyKey: MergedSection.routeKeyOf(context));
    _c.load().then((_) => _openFocused());
    _folds.load().then((_) {
      if (mounted) setState(() {});
    });
    OrderPrefs.load(balancePeriodOrderKey, balancePeriodOrderFields, balancePeriodDefaultOrder).then((v) {
      if (mounted && v != _olderOrder) setState(() => _olderOrder = v);
    });
    // «كل الشركات»: اسم المفتوحة لعنوان تفاصيلها تحت جدول الشركات
    if (MergedMode.active.value) {
      MergedMode.openKey().then((k) {
        final name = k == null ? null : MergedMode.companyOf(k)?.name;
        if (mounted && name != null) setState(() => _openName = name);
      });
    }
  }

  String? _openName;

  /// البحث بكلّ الفترات (٢٨ نوفمبر — «تطلعلك خانة بحث رئيسية… وهيه تبحوش بكل الفترات»): النصّ يُرسل بعد ٣٥٠ms، والنتائج مكان
  /// الفترات حتى يُمسح البحث (✕ أو حذف النصّ).
  Timer? _searchDebounce;
  String _gtext = '';
  String _gq = '';
  int _searchEpoch = 0;

  void _onGlobalSearch(String text) {
    setState(() => _gtext = text);
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      final q = text.trim();
      if (mounted && q != _gq) setState(() => _gq = q);
    });
  }

  void _clearGlobalSearch() {
    _searchDebounce?.cancel();
    setState(() {
      _gtext = '';
      _gq = '';
      _searchEpoch++; // الحقل يُبنى من جديد فارغاً
    });
  }

  Widget _globalSearchBox() => Stack(
        alignment: AlignmentDirectional.centerEnd,
        children: [
          KeyedSubtree(
            key: ValueKey('bal-gsearch-epoch-$_searchEpoch'),
            child: RpSearchBox(key: const ValueKey('bal-gsearch'), query: '', hint: balanceSearchHint, onChanged: _onGlobalSearch),
          ),
          if (_gtext.isNotEmpty)
            IconButton(
              key: const ValueKey('bal-gsearch-clear'),
              tooltip: tl('مسح البحث'),
              onPressed: _clearGlobalSearch,
              icon: Icon(LucideIcons.x300, size: 18, color: AppColors.textLow),
            ),
        ],
      );

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _c.dispose();
    super.dispose();
  }

  /// شحنٌ جديد — أو، والفترة المفتوحة تنتظر مبلغها، كتابة مبلغها هي (الخادم يرفض شحناً فوقها).
  Future<void> _new() async {
    final wait = _c.data?.waitingAmount;
    final o = await showBalanceTopupSheet(context, period: wait, amountOnly: wait != null, companyKey: _c.companyKey);
    if (o != null) _c.apply(o);
  }

  /// تفاصيل الفترة — و[filter] حين فُتحت من رقمٍ («ديون الفترة» ⇒ «ديون باقية»: لمس الرقم يفتح حركاته كبقيّة التقارير).
  void _detail(BalancePeriod p, {BalanceFilter filter = BalanceFilter.all, bool askClose = false}) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => BalancePeriodScreen(controller: _c, periodId: p.id, initialFilter: filter, askClose: askClose)));
  }

  /// فترة الإشعار ([BalanceReportsScreen.focusPeriodId]) بعد أوّل لوحة — مرّةً واحدة. لم تُقرأ اللوحة ⇒ الشاشة برسالتها كما هي؛
  /// حُذفت الفترة منذ الإشعار ⇒ يُقال ذلك والقائمة كما هي.
  bool _focusDone = false;
  void _openFocused() {
    final id = widget.focusPeriodId;
    if (id == null || _focusDone || !mounted) return;
    _focusDone = true;
    final data = _c.data;
    if (data == null) return;
    final p = data.periodOf(id);
    if (p == null) {
      showSheetSnack(context, tl('لم تعد هذه الفترة موجودة — حُذف شحنها'), isError: true);
      return;
    }
    _detail(p, askClose: widget.askClose);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final desktop = DesktopScope.of(context);
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final data = _c.data;
        final on = (data?.featureEnabled ?? false) && _c.canWrite;
        final wait = data?.waitingAmount != null;
        final newKey = ValueKey(wait ? 'bal-amount-btn' : 'bal-new');
        final newLabel = wait ? tl('كتابة مبلغ الشحن') : tl('شحن جديد');
        final newIcon = wait ? LucideIcons.pencil300 : LucideIcons.plus300;
        return Scaffold(
          backgroundColor: AppColors.bg,
          appBar: AppBar(
            backgroundColor: AppColors.bg,
            title: Text(BalanceReportsScreen.title, style: AppType.title(color: AppColors.textHi)),
            actions: [
              if (on && desktop)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: Sp.md),
                  child: TextButton.icon(key: newKey, onPressed: _new, icon: Icon(newIcon, size: 16), label: Text(newLabel)),
                ),
            ],
          ),
          floatingActionButton: on && !desktop && data!.periods.isNotEmpty
              ? FloatingActionButton.extended(
                  key: newKey,
                  // بلا وسم Hero: الزرّ يتبدّل («شحن جديد» ⇄ «كتابة مبلغ الشحن») وشاشة التفاصيل فوقه — والتبديل يُبقي القديم والجديد
                  // لحظةً معاً، فوسمٌ واحد لهما يُسقط انتقال الرجوع («multiple heroes share the same tag»).
                  heroTag: null,
                  backgroundColor: AppColors.brand,
                  foregroundColor: AppColors.onBrand,
                  onPressed: _new,
                  icon: Icon(newIcon, size: 16),
                  label: Text(newLabel),
                )
              : null,
          body: MergedSectionBody(child: SafeArea(child: _body(data))),
        );
      },
    );
  }

  /// شركاتٌ يخدمها القسم (كـ[BalanceReportsScreen.mergedPage]).
  static List<MergedCompany> get _served => [
        for (final c in MergedDashboardApi.countable())
          if (c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit) c,
      ];

  /// «كل الشركات» و«الكل» في الشريط (٢٢ نوفمبر — بند المقترح: «بـ«كل الشركات» يظهر جدول المحصَّل والمتبقّي والربح لكلّ شركة»):
  /// الجدول فوق تفاصيل المفتوحة (القسم تحت «الكل» يعرضها كما كان)، ولمسة شركةٍ تختارها في الشريط فيُعرض القسم لها.
  Widget? _companies() {
    final cs = _served;
    if (!MergedMode.active.value || MergedMode.focused != null || cs.length < 2) return null;
    final open = _openName;
    return Column(
      key: const ValueKey('bal-companies'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BalanceCompaniesCard(
          key: ValueKey('bal-companies-${[for (final c in cs) c.key].join(',')}'),
          companies: cs,
          onPick: (c) => MergedMode.focus.value = c.key,
        ),
        const SizedBox(height: Sp.lg),
        Text(open == null ? tl('تفاصيل الشركة المفتوحة') : tl('تفاصيل «{0}» — المفتوحة', [open]), style: AppType.bodyBold(color: AppColors.textHi)),
      ],
    );
  }

  /// رسالةٌ (لا فترات، غير مفعّلة، تعذّرت) — وفوقها جدول الشركات حين يُعرض.
  Widget _framed(Widget message) {
    final top = _companies();
    if (top == null) return message;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0), child: top),
        Expanded(child: message),
      ],
    );
  }

  Widget _body(BalanceOverview? data) {
    if (data == null) {
      if (_c.loading) return _framed(const LookLoading(child: Center(child: CircularProgressIndicator())));
      return _framed(_Message(
        key: const ValueKey('bal-error'),
        icon: LucideIcons.triangleAlert300,
        tone: AppTone.danger,
        title: tl('تعذّر تحميل تقارير الأرصدة'),
        body: _c.error ?? tl('حاول بعد قليل'),
        action: 'أعد المحاولة',
        actionKey: const ValueKey('bal-retry'),
        onAction: () {
          setState(() => _c.loading = true);
          _c.load();
        },
      ));
    }
    if (!data.featureEnabled) {
      return _framed(_Message(key: ValueKey('bal-off'), icon: LucideIcons.walletCards300, tone: AppTone.neutral, title: tl('تقارير الأرصدة غير مفعّلة لحسابك بعد'), body: tl('راسل الدعم لتفعيلها.')));
    }
    if (data.periods.isEmpty) {
      return _framed(_Message(
        key: const ValueKey('bal-empty'),
        icon: LucideIcons.walletCards300,
        tone: AppTone.brand,
        title: tl('سجّل أوّل شحن للرصيد'),
        body: _c.canWrite
            ? tl('اكتب تاريخ الشحن ومبلغه، ويحسب النظام من سجلّاته كم حصّلت منه وكم بقي حتى يعود مبلغه — حتى لو كان تاريخه قديماً.')
            : _c.employeeReadOnly
                ? BalanceReportsController.employeeReadOnlyText
                : _c.companyKey != null
                    ? tl('للعرض هنا — تسجيل الشحن لهذه الشركة من صفحتها.')
                    : tl('لم يُسجَّل شحنٌ للرصيد بعد.'),
        action: _c.canWrite ? 'شحن جديد' : null,
        actionKey: const ValueKey('bal-first'),
        onAction: _c.canWrite ? _new : null,
      ));
    }
    final periods = data.periods;
    final older = balanceSortPeriods(periods.skip(1).toList(), _olderOrder);
    final outside = data.outside;
    final notes = data.qualityNotes;
    final top = _companies();
    return RefreshIndicator(
      onRefresh: _c.load,
      color: AppColors.brand,
      child: ListView(
        key: const ValueKey('bal-list'),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 96),
        children: [
          if (top != null) ...[top, const SizedBox(height: Sp.sm)],
          Text(tl('لكلّ شحن رصيد: ما حصّلته منه، والمتبقّي حتى يعود مبلغه، وربحك'), style: AppType.muted(color: AppColors.textMid)),
          if (_c.employeeReadOnly) ...[
            const SizedBox(height: Sp.x6),
            Text(BalanceReportsController.employeeReadOnlyText,
                key: const ValueKey('bal-employee-readonly'), style: AppType.micro(color: AppTone.warning.onSoft)),
          ] else if (!_c.canWrite && _c.companyKey != null) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('للعرض هنا — تسجيل الشحن والتسوية والإغلاق لهذه الشركة من صفحتها.'),
                key: const ValueKey('bal-routed-readonly'), style: AppType.micro(color: AppTone.warning.onSoft)),
          ],
          const SizedBox(height: Sp.md),
          _globalSearchBox(),
          const SizedBox(height: Sp.md),
          // البحث: النتائج مكان الفترات — مفتاحها النصّ واللوحة (كتابةٌ تعيد البحث بأرقامها الجديدة)
          if (_gq.isNotEmpty)
            BalanceSearchView(key: ValueKey('bal-gsearch-view-$_gq-${_c.version}'), controller: _c, q: _gq, onOpen: (p) => _detail(p))
          else ...[
          // الفترة الأحدث: كرتها الكبير (المبلغ وما اكتمل منه وتنبيهها وأزرارها) ثمّ أرقامها الأربعة ببطاقات التقارير الموحّدة —
          // «ديون الفترة» تفتح ديونها الباقية
          BalancePeriodHero(period: periods.first, live: _c.live, controller: _c, onDetail: () => _detail(periods.first)),
          const SizedBox(height: Sp.sm),
          BalanceStats(period: periods.first, onDebts: () => _detail(periods.first, filter: BalanceFilter.open)),
          if (periods.length > 1) ...[
            const SizedBox(height: Sp.xl),
            _previousTitle(older),
            if (_folds.open('periods'))
              for (final p in older) ...[
                const SizedBox(height: Sp.sm),
                _PeriodCard(key: ValueKey('bal-period-${p.id}'), period: p, controller: _c, onDetail: () => _detail(p)),
              ],
          ],
          if (outside.isNotEmpty || notes.isNotEmpty) ...[
            const SizedBox(height: Sp.lg),
            RpCard(
              key: const ValueKey('bal-outside'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (outside.isNotEmpty) ...[
                    RpTitle(
                      icon: LucideIcons.arrowLeftRight300,
                      title: tl('خارج حساب الشحن'),
                      tone: RpTone.info,
                      trailing: Text(rpNum(outside.fold<num>(0, (s, o) => s + o.value)), style: AppType.pillBold(color: AppColors.textMid)),
                      fold: _folds.fold('outside', setState),
                    ),
                    if (_folds.open('outside')) ...[
                      const SizedBox(height: Sp.sm),
                      Text(tl('مبالغ دخلت من غير تفعيلات الفترات — لا تُحسب ضمن مبلغ أيّ شحن.'), style: AppType.micro(color: AppColors.textMid)),
                      const SizedBox(height: Sp.sm),
                      for (final o in outside) BalanceLine(key: ValueKey('bal-outside-${o.id}'), label: o.label, value: balanceIqd(o.value)),
                    ],
                  ],
                  // ملاحظات الدقّة تُقرأ دائماً — لا تُطوى مع ما فوقها
                  for (final n in notes)
                    Padding(
                      padding: EdgeInsets.only(top: outside.isEmpty && n == notes.first ? 0 : Sp.sm),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.triangleAlert300, size: 13, color: AppTone.warning.onSoft)),
                          const SizedBox(width: Sp.x6),
                          Expanded(child: Text(n, key: const ValueKey('bal-quality'), style: AppType.micro(color: AppTone.warning.onSoft))),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          ],
        ],
      ),
    );
  }

  /// عنوان «الفترات السابقة» يُطوى — وما ينتظر الإغلاق منها يُذكر تحته ما دام مطويّاً فلا يغيب (سطرٌ يلتفّ، لا شارةٌ تزاحم العنوان).
  Widget _previousTitle(List<BalancePeriod> older) {
    final waiting = older.where((p) => p.state == BalanceState.waiting).length;
    final open = _folds.open('periods');
    return RpCard(
      key: const ValueKey('bal-previous'),
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(
            icon: LucideIcons.history300,
            title: tl('الفترات السابقة'),
            tone: RpTone.neutral,
            trailing: Text('${older.length}', style: AppType.pillBold(color: AppColors.textMid)),
            fold: _folds.fold('periods', setState),
          ),
          if (!open && waiting > 0) ...[
            const SizedBox(height: Sp.x6),
            Text(waiting == 1 ? tl('فترةٌ بانتظار الإغلاق') : tl('{0} فترات بانتظار الإغلاق', [waiting]),
                key: const ValueKey('bal-previous-waiting'), style: AppType.microBold(color: AppTone.warning.onSoft)),
          ],
          if (open && older.length > 1) ...[
            const SizedBox(height: Sp.md),
            RpSortChips(key: const ValueKey('bal-older-sort'), fields: balancePeriodOrderFields, value: _olderOrder, onPick: _pickOlderOrder),
          ],
        ],
      ),
    );
  }

  /// نقرة رقاقة: الحقل غير المرتَّب به يرتّب بـ«الأنفع» (المبالغ الأكبر أوّلاً)، والمرتَّب به يقلب — ويُحفظ على هذا الجهاز.
  void _pickOlderOrder(String key) {
    for (final f in balancePeriodOrderFields) {
      if (f.key != key) continue;
      final next = nextOrder(_olderOrder, f);
      setState(() => _olderOrder = next);
      OrderPrefs.save(balancePeriodOrderKey, next);
      return;
    }
  }
}

// ─────────────────────────── قطع مشتركة ───────────────────────────

class _Message extends StatelessWidget {
  const _Message({super.key, required this.icon, required this.tone, required this.title, required this.body, this.action, this.actionKey, this.onAction});
  final IconData icon;
  final AppTone tone;
  final String title;
  final String body;
  final String? action;
  final Key? actionKey;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Sp.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.lg)),
              child: Icon(icon, size: 24, color: tone.fill),
            ),
            const SizedBox(height: Sp.lg),
            Text(title, textAlign: TextAlign.center, style: AppType.cardTitleBold(color: AppColors.textHi)),
            const SizedBox(height: Sp.x6),
            Text(body, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
            if (action != null) ...[
              const SizedBox(height: Sp.lg),
              FilledButton.icon(
                key: actionKey,
                onPressed: onAction,
                icon: Icon(onAction == null ? LucideIcons.loader300 : LucideIcons.plus300, size: 16),
                label: Text(action!),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.brand,
                  minimumSize: const Size(180, 50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// سطر «تسمية ← قيمة»: التسمية تلتفّ والقيمة لا تُقصّ (تصغر إن ضاق السطر).
class BalanceLine extends StatelessWidget {
  const BalanceLine({super.key, required this.label, required this.value, this.strong = false, this.valueColor});
  final String label;
  final String value;
  final bool strong;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final style = strong ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textMid);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label, maxLines: 3, overflow: TextOverflow.ellipsis, style: style)),
            const SizedBox(width: Sp.md),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.55),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerEnd,
                child: Text(
                  value,
                  maxLines: 1,
                  style: (strong ? AppType.bodyBold(color: valueColor ?? AppColors.textHi) : AppType.bodyStrong(color: valueColor ?? AppColors.textBody))
                      .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// ما اكتمل من مبلغ الشحنة: الأخضر ما دخل («طبّلك»)، ولون العلامة ما أضافه بـ«تسوية الرصيد».
class BalanceProgress extends StatelessWidget {
  const BalanceProgress({super.key, required this.period, this.height = 10});
  final BalancePeriod period;
  final double height;

  @override
  Widget build(BuildContext context) {
    final total = period.amount <= 0 ? 1.0 : period.amount;
    final got = ((period.collected / total) * 1000).round().clamp(0, 1000);
    final adj = ((period.adjustmentsSum / total) * 1000).round().clamp(0, 1000 - got);
    final rest = 1000 - got - adj;
    return Semantics(
      label: tl('اكتمل {0}% من مبلغ الشحن', [(period.progress * 100).round()]),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(R.pill),
        child: SizedBox(
          height: height,
          // stretch: مربّعٌ ملوَّن بلا ابنٍ يأخذ أصغر ارتفاعٍ يُسمح به — بلا التمديد يصير صفراً ولا يُرى الشريط
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (got > 0) Expanded(flex: got, child: ColoredBox(color: AppColors.success)),
              if (adj > 0) Expanded(flex: adj, child: ColoredBox(color: AppColors.brandAccent)),
              if (rest > 0) Expanded(flex: rest, child: ColoredBox(color: AppColors.surfaceSunken)),
            ],
          ),
        ),
      ),
    );
  }
}

/// الأرقام الأربعة ببطاقات التقارير الموحّدة: المحصَّل · المتبقّي · ديون الفترة · ربحك — بعمودين وارتفاعٍ واحد لكلّ صفّ، والرقم
/// يصغر ولا يُقصّ، وتحته سطوره كاملة. «ديون الفترة» تُلمس ([onDebts]) فتفتح ديونها الباقية.
class BalanceStats extends StatelessWidget {
  const BalanceStats({super.key, required this.period, this.onDebts});
  final BalancePeriod period;
  final VoidCallback? onDebts;

  @override
  Widget build(BuildContext context) {
    final p = period;
    final mg = p.managers;
    final profitSub = p.pocketOutstanding > 0
        ? tl('دفعت {0} بالتسوية ولم تعُد بعد', [formatIQD(p.pocketOutstanding)])
        : p.isClosed && p.lateProfit > 0
            ? tl('منها بعد الإغلاق {0}', [formatIQD(p.lateProfit)])
            : p.net < 0
                ? tl('يبدأ بعد أن يعود مبلغ الشحن')
                : null;
    final kpis = [
      RpKpi(
        id: 'collected',
        icon: LucideIcons.handCoins300,
        tone: RpTone.money,
        label: tl('المحصَّل'),
        // بإشارته: السحب من المدراء قد يجعله سالباً (rpMoney لا يُسقط «−» كـformatIQD)
        value: p.collected,
        hints: [
          tl('نقد التفعيلات {0}', [formatIQD(p.cashNow)]),
          tl('تسديد ديونها {0}', [formatIQD(p.paidIn)]),
          // المدراء الفرعيّون داخل الرقم (حين يفتح الخادم مفتاحهم): ما دخل منهم، وما رُدّ لهم بالسحب
          if (mg != null && mg.cash + mg.paidIn + mg.feesCash > 0) tl('من المدراء الفرعيّين {0}', [formatIQD(mg.cash + mg.paidIn + mg.feesCash)]),
          if (mg != null && mg.withdrawn > 0) tl('ناقص سحبٍ من المدراء {0}', [formatIQD(mg.withdrawn)]),
          // «الحوالات» (٢٦ نوفمبر، كالموقع): ما استُلم حوالةً ولم يُسحب — خارج الرقم حتى السحب
          if (balanceTwPendingLine(p) case final tw?) tw,
        ],
      ),
      // بلا مبلغ شحن بعد: المحصَّل والديون حقيقيّان؛ المتبقّي والربح لا يُعرفان قبل المبلغ («—» لا صفر)
      p.amountPending
          ? RpKpi(id: 'remaining', icon: LucideIcons.scale300, tone: RpTone.neutral, label: tl('المتبقّي'), value: 0, display: '—', hints: [tl('يظهر بعد كتابة مبلغ الشحن')])
          : p.remaining > 0
              ? RpKpi(
                  id: 'remaining',
                  icon: LucideIcons.scale300,
                  tone: RpTone.debt,
                  label: tl('المتبقّي'),
                  value: p.remaining,
                  hints: [p.adjustmentsSum > 0 ? tl('بعد تسوية {0}', [formatIQD(p.adjustmentsSum)]) : tl('حتى يعود مبلغ الشحن')],
                )
              : RpKpi(
                  id: 'remaining',
                  icon: LucideIcons.circleCheck300,
                  tone: RpTone.money,
                  label: tl('المتبقّي'),
                  value: 0,
                  display: tl('مكتمل'),
                  hints: [p.adjustmentsSum > 0 ? tl('منها تسوية {0}', [formatIQD(p.adjustmentsSum)]) : tl('عاد مبلغ الشحن كاملاً')],
                ),
      RpKpi(
        id: 'debts',
        icon: LucideIcons.clock300,
        tone: p.debtsOpen > 0 ? RpTone.debt : RpTone.money,
        label: tl('ديون الفترة'),
        value: p.debtsOpen,
        hints: [tl('باقية من أصل {0}', [formatIQD(p.debtsCreated)]), if (mg != null && mg.open > 0) tl('منها على المدراء {0}', [formatIQD(mg.open)])],
      ),
      p.amountPending
          ? RpKpi(id: 'profit', icon: LucideIcons.trendingUp300, tone: RpTone.neutral, label: tl('ربحك'), value: 0, display: '—', hints: [tl('يُحسب بعد كتابة مبلغ الشحن')])
          : RpKpi(id: 'profit', icon: LucideIcons.trendingUp300, tone: RpTone.brand, label: tl('ربحك'), value: p.profit, hints: [if (profitSub != null) profitSub]),
    ];
    return RpKpiGrid(
      kpis: kpis,
      compareWith: '',
      keyPrefix: 'bal-stat-',
      // ديونٌ للفترة ⇒ «ديون الفترة» تفتح الباقي منها (لا «›» على رقمٍ لا حركات خلفه)
      tappable: (k) => k.id == 'debts' && p.debtsCreated > 0,
      onTap: onDebts == null ? null : (_) => onDebts!(),
    );
  }
}

class BalanceBannerBox extends StatelessWidget {
  const BalanceBannerBox({super.key, required this.kind, required this.text});
  final BalanceBannerKind kind;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tone = kind == BalanceBannerKind.done ? AppTone.success : AppTone.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
      decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(kind == BalanceBannerKind.done ? LucideIcons.circleCheck300 : LucideIcons.triangleAlert300, size: 16, color: tone.onSoft),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(text, style: AppType.bodyBold(color: tone.onSoft))),
        ],
      ),
    );
  }
}

/// سطور «تسوية الرصيد» المسجّلة على الفترة، وحذف الواحدة ما دامت الفترة غير مغلقة.
class BalanceAdjustmentsList extends StatelessWidget {
  const BalanceAdjustmentsList({super.key, required this.period, required this.controller});
  final BalancePeriod period;
  final BalanceReportsController controller;

  @override
  Widget build(BuildContext context) {
    if (period.adjustments.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.md), border: Border.all(color: AppColors.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: AppColors.surfaceSunken,
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
            child: Text(tl('تسويات الرصيد'), style: AppType.microBold(color: AppColors.textHi)),
          ),
          for (final a in period.adjustments) ...[
            Divider(height: 1, thickness: 1, color: AppColors.divider),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: Sp.md, end: Sp.xs, top: Sp.x6, bottom: Sp.x6),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${a.source.label} · ${balanceDay(a.createdAtMs)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
                        if (a.note != null) Text(a.note!, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textBody)),
                      ],
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerEnd,
                      child: Text(balanceIqd(a.amount), maxLines: 1, style: AppType.bodyBold(color: AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    ),
                  ),
                  if (!period.isClosed && controller.canWrite)
                    IconButton(
                      key: ValueKey('bal-unadjust-${a.id}'),
                      tooltip: tl('حذف التسوية'),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(LucideIcons.trash2300, size: 16, color: AppColors.textMid),
                      onPressed: () => confirmBalanceUnadjust(context, controller, period, a),
                    )
                  else
                    const SizedBox(width: Sp.sm),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// أزرار الفترة: بلا مبلغ ⇒ «كتابة مبلغ الشحن»، المعوز ⇒ «تسوية الرصيد»، اكتمل ⇒ «إغلاق الفترة»، مغلقة ⇒ «إلغاء الإغلاق» — إلّا
/// التي صار في الفترة التي بعدها حركة: إغلاقها نهائيّ، والسبب مكتوبٌ بمكان الزرّ.
class BalanceActions extends StatelessWidget {
  const BalanceActions({super.key, required this.period, required this.controller, this.onDetail, this.showAmount = true});
  final BalancePeriod period;
  final BalanceReportsController controller;
  final VoidCallback? onDetail;

  /// «كتابة مبلغ الشحن» للفترة بلا مبلغ: الكرت الكبير يُطفئه — زرّ الشاشة نفسه (العائم/الشريط) بهذا الاسم فلا يُكرَّر فيه.
  final bool showAmount;

  @override
  Widget build(BuildContext context) {
    final p = period;
    final w = controller.canWrite;
    // للعرض وحده بلا «التفاصيل» ⇒ لا شيء (لا عمودٌ فارغ يأخذ مكاناً)
    if (!w && onDetail == null) return const SizedBox.shrink();
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button));
    final primary = FilledButton.styleFrom(backgroundColor: AppColors.brand, minimumSize: const Size.fromHeight(50), shape: shape);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (w && showAmount && p.amountPending && !p.isClosed)
          FilledButton.icon(
            key: ValueKey('bal-amount-${p.id}'),
            onPressed: () async {
              final o = await showBalanceTopupSheet(context, period: p, amountOnly: true, companyKey: controller.companyKey);
              if (o != null) controller.apply(o);
            },
            icon: const Icon(LucideIcons.pencil300, size: 18),
            label: Text(tl('كتابة مبلغ الشحن')),
            style: primary,
          ),
        if (w && p.canClose)
          FilledButton.icon(
            key: ValueKey('bal-close-${p.id}'),
            onPressed: () => confirmBalanceClose(context, controller, p),
            icon: const Icon(LucideIcons.circleCheck300, size: 18),
            label: Text(tl('إغلاق الفترة')),
            style: primary,
          ),
        if (w && !p.isClosed && !p.amountPending && p.remaining > 0)
          FilledButton.icon(
            key: ValueKey('bal-adjust-${p.id}'),
            onPressed: () async {
              final o = await showBalanceAdjustSheet(context, p, companyKey: controller.companyKey);
              if (o != null) controller.apply(o);
            },
            icon: const Icon(LucideIcons.scale300, size: 18),
            label: Text(tl('تسوية الرصيد')),
            style: primary,
          ),
        if (onDetail != null) ...[
          if (w && !p.isClosed) const SizedBox(height: Sp.sm),
          OutlinedButton.icon(
            key: ValueKey('bal-detail-${p.id}'),
            onPressed: onDetail,
            icon: const Icon(LucideIcons.listTree300, size: 18),
            label: Text(tl('الحركات والتفاصيل')),
            style: OutlinedButton.styleFrom(foregroundColor: AppColors.textHi, minimumSize: const Size.fromHeight(50), shape: shape, side: BorderSide(color: AppColors.borderStrong)),
          ),
        ],
        if (w && p.isClosed && !p.reopenLocked) ...[
          const SizedBox(height: Sp.xs),
          TextButton.icon(
            key: ValueKey('bal-reopen-${p.id}'),
            onPressed: () => confirmBalanceReopen(context, controller, p),
            icon: const Icon(LucideIcons.undo2300, size: 16),
            label: Text(tl('إلغاء الإغلاق')),
            style: TextButton.styleFrom(foregroundColor: AppColors.textMid),
          ),
        ],
        // مقفلة: الزرّ لا يُعرض ليُرفض — بمكانه سببه
        if (w && p.isClosed && p.reopenLocked)
          Padding(
            key: ValueKey('bal-reopen-locked-${p.id}'),
            padding: const EdgeInsets.only(top: Sp.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.lock300, size: 14, color: AppColors.textMid)),
                const SizedBox(width: Sp.x6),
                Expanded(child: Text(tl('إغلاق هذه الفترة نهائيّ — في الفترة التي بعدها حركات'), style: AppType.micro(color: AppColors.textMid))),
              ],
            ),
          ),
      ],
    );
  }
}

/// الفترة الأحدث: كرتٌ كبير بكلّ أرقامها وتنبيهها وأزرارها.
class BalancePeriodHero extends StatelessWidget {
  const BalancePeriodHero({super.key, required this.period, required this.controller, this.live, this.onDetail});
  final BalancePeriod period;
  final BalanceReportsController controller;
  final double? live;
  final VoidCallback? onDetail;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = period;
    final banner = balanceBanner(p, live);
    final showLive = live != null && p.state == BalanceState.running;
    final pending = p.amountPending;
    // فُتحت بإغلاق سابقتها والمفتاح مفتوح: لا تُحذف (الرجوع بإلغاء إغلاق السابقة) — فلا زرّ يُضغط ليُرفض
    final pinned = controller.data?.pinned(p) ?? false;
    final tone = balanceStateRpTone(p.state);
    // الكرت الكبير بشكل التقارير الموحّدة (RpHeroKpi): حدٌّ بلون حال الفترة ومربّع أيقونتها، والأزرار بداخله فسطحه Material
    return BalanceTapCard(
      key: const ValueKey('bal-hero'),
      tint: tone.fg,
      child: Padding(
        padding: const EdgeInsets.all(Sp.lg),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RpIconBox(icon: LucideIcons.walletCards300, tone: tone, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: Sp.sm,
                      runSpacing: Sp.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(balancePeriodTitle(p), style: AppType.cardTitleBold(color: AppColors.textHi)),
                        ToneChip(key: const ValueKey('bal-state'), label: p.state.label, tone: balanceStateTone(p.state), dense: true),
                        if (pending) ToneChip(key: ValueKey('bal-no-amount'), label: tl('بلا مبلغ'), tone: AppTone.warning, dense: true),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text('${balancePeriodRange(p)}${p.note == null ? '' : ' · ${p.note}'}', maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
                  ],
                ),
              ),
              if (!p.isClosed && controller.canWrite) ...[
                IconButton(
                  key: ValueKey('bal-edit-${p.id}'),
                  tooltip: pending ? tl('كتابة مبلغ الشحن') : tl('تعديل الشحن'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(LucideIcons.pencil300, size: 17, color: AppColors.textMid),
                  onPressed: () async {
                    final o = await showBalanceTopupSheet(context, period: p, amountOnly: pending, pinned: pinned, companyKey: controller.companyKey);
                    if (o != null) controller.apply(o);
                  },
                ),
                if (!pinned)
                  IconButton(
                    key: ValueKey('bal-delete-${p.id}'),
                    tooltip: tl('حذف الشحن'),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(LucideIcons.trash2300, size: 17, color: AppColors.textMid),
                    onPressed: () => confirmBalanceDelete(context, controller, p),
                  ),
              ],
            ],
          ),
          const SizedBox(height: Sp.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(tl('مبلغ الشحن'), style: AppType.micro(color: AppColors.textMid)),
              const SizedBox(width: Sp.md),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: pending
                      ? Text(tl('لم يُكتب بعد'), key: const ValueKey('bal-amount'), maxLines: 1, style: AppType.cardTitleBold(color: AppTone.warning.onSoft))
                      : moneyText(
                          balanceIqd(p.amount),
                          key: const ValueKey('bal-amount'),
                          maxLines: 1,
                          style: AppType.amount(color: AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                ),
              ),
            ],
          ),
          // بلا مبلغ: لا شريط ولا نسبة (لا مبلغ يُقاس عليه)
          if (!pending) ...[
            const SizedBox(height: Sp.sm),
            BalanceProgress(period: p),
          ],
          const SizedBox(height: Sp.x6),
          Row(
            children: [
              Expanded(
                child: Text(
                  tl('المحصَّل {0}{1}', [formatIQD(p.collected), p.adjustmentsSum > 0 ? tl(' + تسوية {0}', [formatIQD(p.adjustmentsSum)]) : '']),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro(color: AppColors.textMid),
                ),
              ),
              if (!pending) Text('${(p.progress * 100).round()}%', key: const ValueKey('bal-percent'), style: AppType.microBold(color: AppColors.textMid)),
            ],
          ),
          // «الحوالات» (٢٦ نوفمبر، كالموقع bal-tw-pending): ما استُلم حوالةً ولم يُسحب — خارج «المحصَّل» حتى «سحب للصندوق»
          if (balanceTwPendingLine(p) case final tw?) ...[
            const SizedBox(height: 2),
            Text.rich(
              key: const ValueKey('bal-tw-pending'),
              TextSpan(children: [
                TextSpan(text: tw, style: AppType.microBold(color: AppTone.warning.onSoft)),
                TextSpan(text: ' — $balanceTwPendingHint', style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
          ],
          if (banner != null) ...[
            const SizedBox(height: Sp.md),
            BalanceBannerBox(key: const ValueKey('bal-banner'), kind: banner.kind, text: banner.text),
          ],
          if (showLive || p.incomeInWindow > 0 || p.transfersCount > 0) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showLive) BalanceLine(key: const ValueKey('bal-live'), label: tl('رصيدك الآن عند الشركة'), value: balanceIqd(live!)),
                  if (p.incomeInWindow > 0) BalanceLine(key: const ValueKey('bal-income'), label: tl('دخلك خلال هذه الفترة من ديونٍ سابقة'), value: balanceIqd(p.incomeInWindow)),
                  if (p.transfersCount > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(
                        tl('{0} تحويل رصيد لمدراء فرعيّين بمبلغ {1} — غير داخلة بالحساب', [p.transfersCount, balanceIqd(p.transfersSum)]),
                        key: const ValueKey('bal-transfers'),
                        style: AppType.micro(color: AppColors.textMid),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (p.adjustments.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            BalanceAdjustmentsList(period: p, controller: controller),
          ],
          const SizedBox(height: Sp.md),
          BalanceActions(period: p, controller: controller, onDetail: onDetail, showAmount: false),
        ],
        ),
      ),
    );
  }
}

/// فترةٌ سابقة: كرتٌ مختصر بأهمّ أرقامها، وتفاصيلها بضغطة.
class _PeriodCard extends StatelessWidget {
  const _PeriodCard({super.key, required this.period, required this.controller, required this.onDetail});
  final BalancePeriod period;
  final BalanceReportsController controller;
  final VoidCallback onDetail;

  @override
  Widget build(BuildContext context) {
    final p = period;
    final facts = <({String label, String value, Color? color})>[
      (label: tl('المحصَّل'), value: formatIQD(p.collected), color: null),
      (label: tl('ديون باقية'), value: formatIQD(p.debtsOpen), color: p.debtsOpen > 0 ? AppTone.danger.onSoft : null),
      p.isClosed
          // الرقم وناقصه معزولان (LTR) فلا يقفز الناقص بعد الرقم في السطر العربيّ
          ? (label: tl('صافي الربح'), value: p.net < 0 ? '\u2066−${formatIQD(p.net.abs())}\u2069' : formatIQD(p.net), color: p.net >= 0 ? AppTone.success.onSoft : AppTone.danger.onSoft)
          : p.amountPending
              ? (label: tl('المتبقّي'), value: '—', color: null)
              : (label: tl('المتبقّي'), value: p.remaining > 0 ? formatIQD(p.remaining) : 'مكتمل', color: p.remaining > 0 ? AppTone.warning.onSoft : AppTone.success.onSoft),
    ];
    final tone = balanceStateRpTone(p.state);
    return BalanceTapCard(
      // بانتظار الإغلاق: حدٌّ كهرمانيّ يلفت إليها بين المغلقة
      tint: p.state == BalanceState.waiting ? tone.fg : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onDetail,
            child: Padding(
              padding: const EdgeInsets.all(Sp.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RpIconBox(icon: p.isClosed ? LucideIcons.lock300 : LucideIcons.walletCards300, tone: tone),
                      const SizedBox(width: Sp.sm),
                      Expanded(
                        flex: 3,
                        child: Wrap(
                          spacing: Sp.sm,
                          runSpacing: Sp.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(balancePeriodTitle(p), style: AppType.bodyBold(color: AppColors.textHi)),
                            ToneChip(label: p.state.label, tone: balanceStateTone(p.state), dense: true),
                          ],
                        ),
                      ),
                      const SizedBox(width: Sp.sm),
                      // Expanded لا Flexible: المبلغ يلزق بحافّة الكرت (Flexible يترك الفراغ الزائد بعده على الشاشة العريضة)
                      Expanded(
                        flex: 2,
                        child: FittedBox(
                          key: ValueKey('bal-period-amount-${p.id}'),
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(p.amountPending ? tl('بلا مبلغ') : balanceIqd(p.amount), maxLines: 1, style: AppType.bodyBold(color: AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(balancePeriodRange(p), style: AppType.micro(color: AppColors.textMid)),
                  const SizedBox(height: Sp.sm),
                  if (!p.amountPending) ...[
                    BalanceProgress(period: p, height: 6),
                    const SizedBox(height: Sp.sm),
                  ],
                  Row(
                    children: [
                      for (final f in facts)
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(f.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textLow)),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: Text(f.value, maxLines: 1, style: AppType.bodyBold(color: f.color ?? AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (p.state == BalanceState.waiting && controller.canWrite)
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
              child: BalanceActions(period: p, controller: controller),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────── التأكيدات ───────────────────────────

Future<void> _runWrite(BuildContext context, BalanceReportsController c, Future<BalanceResult<BalanceOverview>> Function() send, String done, {VoidCallback? after}) async {
  final r = await send();
  if (!context.mounted) return;
  if (!r.ok) {
    showSheetSnack(context, r.message ?? tl('تعذّر التنفيذ — أعد المحاولة'), isError: true);
    // الخادم رفض لحالٍ تغيّرت بعد آخر قراءة (قُفل الإلغاء، أو فترةٌ بلا مبلغ): اللوحة تُقرأ ثانيةً فتُعرض الحال كما هي
    if (balanceStaleCodes.contains(r.code)) c.load();
    return;
  }
  c.apply(r.data!);
  showSheetSnack(context, done);
  after?.call();
}

/// رفضٌ معناه أنّ ما على الشاشة قديم — تُقرأ اللوحة بعده.
const balanceStaleCodes = {'REOPEN_LOCKED', 'AMOUNT_PENDING', 'AUTO_PERIOD', 'START_PINNED'};

Future<void> confirmBalanceClose(BuildContext context, BalanceReportsController c, BalancePeriod p) async {
  // آخر فترة والمفتاح مفتوح: الإغلاق يفتح بعدها فترةً بلا مبلغ — يُقال قبل الضغط
  final opensNext = (c.data?.autoNext ?? false) && p.state == BalanceState.running;
  final ok = await showConfirmSheet(
    context,
    title: tl('إغلاق الفترة'),
    subtitle: balancePeriodTitle(p),
    message: tl('تغلق الفترة بمبلغها {0}؟\nبعد الإغلاق، كلّ ما يتسدّد من ديونها ({1} باقية) ينحسب ربح.'
        '{2}', [balanceIqd(p.amount), balanceIqd(p.debtsOpen), opensNext ? tl('\nتُفتح بعدها فترة جديدة بلا مبلغ شحن، وكلّ تفعيلٍ بعد الإغلاق يُحسب عليها. إلغاء الإغلاق ممكن حتى أوّل حركة في الفترة الجديدة.') : '']),
    confirmLabel: tl('إغلاق الفترة'),
    icon: LucideIcons.circleCheck300,
  );
  if (ok != true || !context.mounted) return;
  await _runWrite(context, c, () => BalanceReportsApi.closePeriod(p.id, companyKey: c.companyKey),
      opensNext ? tl('أُغلقت الفترة وفُتحت فترة جديدة — اكتب مبلغ شحنها') : tl('أُغلقت الفترة'));
}

Future<void> confirmBalanceReopen(BuildContext context, BalanceReportsController c, BalancePeriod p) async {
  // التي فُتحت بإغلاقها وما زالت بلا مبلغ (ولا حركة — وإلّا لكان الإلغاء مقفلاً): تُحذف مع الإلغاء — يُقال قبل الضغط
  final after = (c.data?.autoNext ?? false) ? c.data!.openedAfter(p) : null;
  final drops = after != null && after.amountPending;
  final ok = await showConfirmSheet(
    context,
    title: tl('إلغاء الإغلاق'),
    subtitle: balancePeriodTitle(p),
    message: drops
        ? tl('إعادة فتح الفترة؟\nالفترة الجديدة التي فُتحت بعدها — بلا مبلغ ولا حركات — تُحذف، وترجع هذه آخر فترة.')
        : tl('إعادة فتح الفترة؟\nما دخل بعد إغلاقها سيُحسب ضمن «المحصَّل» لا ضمن الربح.'),
    confirmLabel: tl('إلغاء الإغلاق'),
    icon: LucideIcons.undo2300,
  );
  if (ok != true || !context.mounted) return;
  await _runWrite(context, c, () => BalanceReportsApi.reopenPeriod(p.id, companyKey: c.companyKey),
      drops ? tl('رجعت الفترة مفتوحة وحُذفت الفترة الجديدة الفارغة') : tl('رجعت الفترة مفتوحة'));
}

Future<void> confirmBalanceDelete(BuildContext context, BalanceReportsController c, BalancePeriod p, {VoidCallback? after}) async {
  final ok = await showConfirmSheet(
    context,
    title: tl('حذف الشحن'),
    subtitle: '${balancePeriodTitle(p)} — ${balanceIqd(p.amount)}',
    message: tl('تُحذف من هذا التقرير هي وتسوياتها.\nحركات المشتركين وديونهم لا تتغيّر.'),
    confirmLabel: tl('حذف'),
    icon: LucideIcons.trash2300,
    tone: AppTone.danger,
  );
  if (ok != true || !context.mounted) return;
  await _runWrite(context, c, () => BalanceReportsApi.deletePeriod(p.id, companyKey: c.companyKey), tl('حُذف الشحن'), after: after);
}

Future<void> confirmBalanceUnadjust(BuildContext context, BalanceReportsController c, BalancePeriod p, BalanceAdjustment a) async {
  final ok = await showConfirmSheet(
    context,
    title: tl('حذف التسوية'),
    subtitle: '${a.source.label} — ${balanceIqd(a.amount)}',
    message: tl('يزيد المتبقّي بقدرها.'),
    confirmLabel: tl('حذف التسوية'),
    icon: LucideIcons.trash2300,
    tone: AppTone.danger,
  );
  if (ok != true || !context.mounted) return;
  await _runWrite(context, c, () => BalanceReportsApi.removeAdjustment(p.id, a.id, companyKey: c.companyKey), tl('حُذفت التسوية'));
}

// ─────────────────────────── شحنة جديدة / تعديلها ───────────────────────────

/// ورقة «شحنة رصيد جديدة» (أو تعديل [period]). تُرجع اللوحة كما صارت عند الخادم، أو null إن تراجع.
/// [amountOnly]: كتابة مبلغ فترةٍ فُتحت بإغلاق سابقتها. [pinned]: فترةٌ تاريخها لحظة إغلاق سابقتها فلا يتغيّر (الخادم يرفضه) —
/// كلاهما بلا تاريخٍ ولا وقت.
Future<BalanceOverview?> showBalanceTopupSheet(BuildContext context,
    {BalancePeriod? period, bool amountOnly = false, bool pinned = false, required String? companyKey}) {
  return showAppSheet<BalanceOverview>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => BalanceTopupSheet(period: period, amountOnly: amountOnly, pinned: pinned, companyKey: companyKey),
  );
}

class BalanceTopupSheet extends StatefulWidget {
  const BalanceTopupSheet({super.key, this.period, this.amountOnly = false, this.pinned = false, this.nowMs, this.companyKey});
  final BalancePeriod? period;

  /// كتابة مبلغ فترةٍ بلا مبلغ (فُتحت بإغلاق سابقتها): المبلغ والملاحظة وحدهما.
  final bool amountOnly;

  /// تعديل فترةٍ تاريخها لحظة إغلاق سابقتها: بلا تاريخٍ ولا وقت.
  final bool pinned;

  /// «كل الشركات»: شركة القسم لحظة فتح الشيت (null = المفتوحة) — الحفظ لها صراحةً، والرأس يسمّيها.
  final String? companyKey;

  /// للاختبار: «الآن» ثابت.
  final int? nowMs;

  @override
  State<BalanceTopupSheet> createState() => _BalanceTopupSheetState();
}

class _BalanceTopupSheetState extends State<BalanceTopupSheet> {
  late final _amountCtrl =
      TextEditingController(text: widget.period == null || widget.period!.amount <= 0 ? '' : AmountShorthand.format(widget.period!.amount.round()));
  late final _noteCtrl = TextEditingController(text: widget.period?.note ?? '');
  late DateTime _at = balanceBaghdad(widget.period?.startedAtMs ?? _now);
  bool _busy = false;

  /// مفتاحٌ واحد لهذه الورقة: إعادة الضغط أو انقطاع الشبكة لا يسجّلان الشحنة مرّتين.
  final String _ref = BalanceReportsApi.newRef('p');

  int get _now => widget.nowMs ?? DateTime.now().millisecondsSinceEpoch;
  int get _amount => AmountShorthand.expand(AmountShorthand.parse(_amountCtrl.text));
  int get _ms => balanceMsFromBaghdad(_at.year, _at.month, _at.day, _at.hour, _at.minute);

  /// بلا تاريخٍ ولا وقت: الفترة تبدأ من لحظة إغلاق سابقتها.
  bool get _fixed => widget.period != null && (widget.amountOnly || widget.pinned);

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String? get _problem {
    if (_amount <= 0) return tl('اكتب مبلغ الشحن');
    if (!_fixed && _ms > _now + 5 * 60 * 1000) return tl('لا يمكن أن يكون تاريخ الشحن في المستقبل');
    return null;
  }

  Future<void> _pickDate() async {
    final today = balanceBaghdad(_now);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_at.year, _at.month, _at.day),
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(today.year, today.month, today.day),
      helpText: tl('تاريخ الشحن'),
      cancelText: tl('رجوع'),
      confirmText: tl('حسناً'),
    );
    if (picked != null && mounted) setState(() => _at = DateTime.utc(picked.year, picked.month, picked.day, _at.hour, _at.minute));
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _at.hour, minute: _at.minute),
      helpText: tl('وقت الشحن'),
      cancelText: tl('رجوع'),
      confirmText: tl('حسناً'),
    );
    if (picked != null && mounted) setState(() => _at = DateTime.utc(_at.year, _at.month, _at.day, picked.hour, picked.minute));
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_problem != null || _busy) return;
    final p = widget.period;
    final amount = _amount;
    final ms = _ms;
    setState(() => _busy = true);
    final r = p == null
        ? await BalanceReportsApi.createPeriod(amount: amount, startedAtMs: ms, note: _noteCtrl.text, clientRef: _ref, companyKey: widget.companyKey)
        : await BalanceReportsApi.updatePeriod(p.id,
            amount: amount, startedAtMs: _fixed || ms == p.startedAtMs ? null : ms, note: _noteCtrl.text, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? (p == null ? tl('تعذّر تسجيل الشحن') : widget.amountOnly ? tl('تعذّر حفظ المبلغ') : tl('تعذّر حفظ التعديل')), isError: true);
      return;
    }
    Navigator.of(context).pop(r.data);
    showSheetSnack(context, p == null ? tl('سُجّل الشحن {0}', [balanceIqd(amount)]) : widget.amountOnly ? tl('حُفظ مبلغ الشحن {0}', [balanceIqd(amount)]) : tl('حُفظ تعديل الشحن'));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final edit = widget.period != null;
    final amountOnly = edit && widget.amountOnly;
    final problem = _problem;
    final time = '${_at.hour.toString().padLeft(2, '0')}:${_at.minute.toString().padLeft(2, '0')}';
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.walletCards300,
        title: amountOnly ? tl('مبلغ الشحن لهذه الفترة') : edit ? tl('تعديل الشحن') : tl('شحن رصيد جديد'),
        // «كل الشركات»: الشركة أوّل الرأس (لا تُقصّ بعد وصفٍ طويل) — خارجها الوصف كما كان
        subtitle: MergedMode.rowCompanyName(widget.companyKey) == null
            ? tl('المبلغ الذي دفعته للشركة — وهو ما يجب أن يعود إليك')
            : tl('في «{0}» — المبلغ الذي دفعته للشركة، وهو ما يجب أن يعود إليك', [MergedMode.rowCompanyName(widget.companyKey)]),
        subtitleMaxLines: 3,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('bal-topup-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (problem ?? (amountOnly ? tl('حفظ المبلغ — {0}', [balanceIqd(_amount)]) : edit ? tl('حفظ التعديل') : tl('تسجيل الشحن — {0}', [balanceIqd(_amount)]))),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: problem == null,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: tl('مبلغ الشحن'),
            child: SheetBox(
              focused: _amount > 0,
              child: AmountTextField(key: const ValueKey('bal-topup-amount'), controller: _amountCtrl, enabled: !_busy, autofocus: !edit || amountOnly, onValue: (_) => setState(() {})),
            ),
          ),
          const SizedBox(height: Sp.lg),
          if (_fixed)
            Text(
              tl('تبدأ هذه الفترة من لحظة إغلاق الفترة التي قبلها ({0}) — تاريخها لا يتغيّر، وكلّ تفعيلٍ بعدها محسوبٌ عليها.', [balanceDayTime(widget.period!.startedAtMs, nowMs: _now)]),
              key: const ValueKey('bal-topup-fixed'),
              style: AppType.muted(color: AppColors.textHint),
            )
          else ...[
            SheetSection(
              label: tl('تاريخ الشحن ووقته'),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: _PickBox(key: const ValueKey('bal-topup-date'), icon: LucideIcons.calendarDays300, text: balanceDay(_ms, nowMs: _now), onTap: _busy ? null : _pickDate),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    flex: 2,
                    child: _PickBox(key: const ValueKey('bal-topup-time'), icon: LucideIcons.clock300, text: time, ltr: true, onTap: _busy ? null : _pickTime),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Sp.sm),
            Text(tl('النظام يحسب من هذا الوقت كلّ تفعيل (نقدي، آجل، جزئي) وتسديد ديونه. بيع الموادّ والمصاريف لا تدخل.'), style: AppType.muted(color: AppColors.textHint)),
          ],
          const SizedBox(height: Sp.lg),
          SheetNoteField(controller: _noteCtrl, hint: tl('ملاحظة (اختياريّ)'), maxLength: 200, enabled: !_busy),
        ],
      ),
    );
  }
}

class _PickBox extends StatelessWidget {
  const _PickBox({super.key, required this.icon, required this.text, this.onTap, this.ltr = false});
  final IconData icon;
  final String text;
  final VoidCallback? onTap;
  final bool ltr;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.lg),
        child: SheetBox(
          child: Row(
            children: [
              Icon(icon, size: 16, color: AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(text, maxLines: 1, textDirection: ltr ? TextDirection.ltr : null, style: AppType.input(color: AppColors.textHi)),
                ),
              ),
            ],
          ),
        ),
      );
}

// ─────────────────────────── تسوية الرصيد ───────────────────────────

/// ورقة «تسوية الرصيد» على [period]. تُرجع اللوحة كما صارت عند الخادم، أو null إن تراجع.
Future<BalanceOverview?> showBalanceAdjustSheet(BuildContext context, BalancePeriod period, {required String? companyKey}) {
  return showAppSheet<BalanceOverview>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => BalanceAdjustSheet(period: period, companyKey: companyKey),
  );
}

class BalanceAdjustSheet extends StatefulWidget {
  const BalanceAdjustSheet({super.key, required this.period, this.companyKey});
  final BalancePeriod period;

  /// «كل الشركات»: شركة القسم لحظة فتح الشيت (null = المفتوحة) — التسوية لها صراحةً، والرأس يسمّيها.
  final String? companyKey;

  @override
  State<BalanceAdjustSheet> createState() => _BalanceAdjustSheetState();
}

class _BalanceAdjustSheetState extends State<BalanceAdjustSheet> {
  late final _amountCtrl = TextEditingController(text: AmountShorthand.format(widget.period.remaining.round()));
  final _noteCtrl = TextEditingController();
  BalanceSource _source = BalanceSource.income;
  bool _busy = false;
  final String _ref = BalanceReportsApi.newRef('j');

  int get _amount => AmountShorthand.expand(AmountShorthand.parse(_amountCtrl.text));

  @override
  void initState() {
    super.initState();
    // «غير ذلك» يطلب ملاحظة: الزرّ يتبدّل مع الكتابة
    _noteCtrl.addListener(_onNote);
  }

  void _onNote() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _noteCtrl.removeListener(_onNote);
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String? get _problem {
    final a = _amount;
    if (a <= 0) return tl('اكتب المبلغ');
    if (a > widget.period.remaining + 0.5) return tl('المبلغ أكبر من المتبقّي ({0})', [balanceIqd(widget.period.remaining)]);
    if (_source == BalanceSource.other && _noteCtrl.text.trim().isEmpty) return tl('اكتب ملاحظة توضّح مصدر المبلغ');
    return null;
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_problem != null || _busy) return;
    final amount = _amount;
    setState(() => _busy = true);
    final r = await BalanceReportsApi.addAdjustment(widget.period.id,
        amount: amount, source: _source, note: _noteCtrl.text, clientRef: _ref, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر تسجيل التسوية'), isError: true);
      return;
    }
    Navigator.of(context).pop(r.data);
    showSheetSnack(context, tl('سُجّلت تسوية {0}', [balanceIqd(amount)]));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = widget.period;
    final problem = _problem;
    const sources = BalanceSource.values;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.scale300,
        title: tl('تسوية الرصيد'),
        subtitle: MergedOps.withCompany(balancePeriodTitle(p), widget.companyKey),
        subtitleMaxLines: 2,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('bal-adjust-save'),
        label: _busy ? tl('جارٍ التسجيل...') : (problem ?? tl('تسجيل التسوية — {0}', [balanceIqd(_amount)])),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: problem == null,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // لا صندوق الخلاصة المشترك: تسميته سطرٌ واحد يُقصّ ورقمه لا يصغر — هنا التسمية تلتفّ والرقم يصغر ولا يفيض
          Container(
            key: const ValueKey('bal-adjust-remaining'),
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm + 2),
            decoration: BoxDecoration(
              color: AppTone.warning.softBg,
              borderRadius: BorderRadius.circular(R.card),
              border: Border.all(color: AppTone.warning.softBorder),
            ),
            child: BalanceLine(label: tl('المتبقّي حتى يكتمل مبلغ الشحن'), value: balanceIqd(p.remaining), strong: true, valueColor: AppTone.warning.onSoft),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('المبلغ الذي تضيفه'),
            child: SheetBox(
              focused: _amount > 0,
              child: AmountTextField(key: const ValueKey('bal-adjust-amount'), controller: _amountCtrl, enabled: !_busy, onValue: (_) => setState(() {})),
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('مصدر المبلغ'),
            child: SheetSegmented(
              key: const ValueKey('bal-adjust-source'),
              labels: [for (final s in sources) s.label],
              selectedIndex: sources.indexOf(_source),
              onSelect: (i) {
                if (!_busy) setState(() => _source = sources[i]);
              },
            ),
          ),
          if (_source == BalanceSource.income && p.incomeInWindow > 0) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('دخلك خلال هذه الفترة من ديونٍ سابقة: {0}', [balanceIqd(p.incomeInWindow)]), key: const ValueKey('bal-adjust-income'), style: AppType.muted(color: AppColors.textMid)),
          ],
          const SizedBox(height: Sp.lg),
          SheetNoteField(
            key: const ValueKey('bal-adjust-note'),
            controller: _noteCtrl,
            hint: _source == BalanceSource.other ? tl('اكتب مصدر المبلغ') : tl('ملاحظة (اختياريّ)'),
            maxLength: 200,
            enabled: !_busy,
          ),
          const SizedBox(height: Sp.sm),
          Text(tl('التسوية تُكمل مبلغ الشحن لتتمكّن من إغلاق الفترة. قيدٌ في هذا التقرير فقط — لا تغيّر صندوقك ولا ديون المشتركين.'), style: AppType.muted(color: AppColors.textHint)),
        ],
      ),
    );
  }
}
