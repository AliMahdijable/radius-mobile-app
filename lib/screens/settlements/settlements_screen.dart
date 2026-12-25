import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/pay_fixes_api.dart';
import '../../api/payment_voids_api.dart';
import '../../api/settlements_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/ar_date.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'settle_widgets.dart';
import 'settle_moves_export.dart';
import 'settle_search_view.dart';
import 'transfer_pots.dart';
import 'tw_cover_line.dart';
import '../../api/transfer_pay_api.dart';
import '../../services/transfer_pay.dart';
import 'sheets/settle_sheet.dart';
import 'sheets/settlement_detail_sheet.dart';
import '../subscribers/sheets/pay_fix_sheet.dart';
import '../subscribers/sheets/payment_void_sheet.dart';
import '../desktop/desk_widgets.dart';
import '../../widgets/merged_section.dart';
import '../../services/merged_text.dart';
import '../../services/merged_mode.dart';
import '../reports/v2/report_kit.dart';
import '../reports/v2/report_prefs.dart';
import '../../api/employee_ledger_api.dart';
import '../employees/salary_due_card.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تسوية الحساب» — صندوق المدير (2026-10-02).
///
/// الصندوق = المُرحَّل + الواصل نقداً (تفعيل نقديّ + تسديد ديون) −
/// الصرفيات، منذ آخر تسوية. التسوية لا تحذف حركة: تحفظ سنداً مرقّماً
/// ويبدأ الحساب الحاليّ من الصفر. القواعد كلّها في الخادم
/// (`server/accountSettlements.js`)، والشاشة تعرض وتؤكّد فقط.
class SettlementsScreen extends StatefulWidget {
  const SettlementsScreen({super.key});

  /// «كل الشركات»: الشاشة بغلاف قسمها (صندوق الشركة المختارة وتسويتها بمكانها — settlements_routed) — من «قوائم أخرى» ومن
  /// «تسوية الحساب ←» (الصرفيات، التقرير الماليّ) معاً، فلا تُفتح يوماً بلا شريطها على صندوق المفتوحة.
  static Widget mergedPage() => MergedSection(
      prefixes: const ['/api/v2/settlements'],
      perms: const ['settlements.view'],
      lockTitle: 'more.settlements'.tr(),
      child: const SettlementsScreen());

  @override
  State<SettlementsScreen> createState() => _SettlementsScreenState();
}

class _SettlementsScreenState extends State<SettlementsScreen> {
  CurrentAccount? _cur;
  bool _loading = true;
  String? _error;
  String? _errorCode;

  List<BoxMovement> _moves = const [];
  bool _movesMore = false;
  bool _movesLoading = false;
  int _movesLimit = 100;
  List<SettlementRecord> _history = const [];
  int _historyTotal = 0;

  /// «رصيد الحوالات» (٢٣ نوفمبر): رصيد زين كاش/ماستر/أخرى خارج الصندوق و«سحب للصندوق» — للشركة المفتوحة وحدها (الخادم لا
  /// يوجّهه في «كل الشركات»). null = لم يُقرأ/تعذّر/قسمٌ لشركةٍ أخرى ⇒ لا بطاقة.
  TransferPotsData? _pots;

  /// «رواتب مستحقّة» (٢٦ نوفمبر): من حلّ راتبه ولم يُصرف — للشركة المفتوحة وحدها (المسار لا يُوجَّه في «كل الشركات»، والموقع
  /// يخفيها للموجَّهة). null أو بلا مستحقّ ⇒ لا بطاقة.
  SalaryDue? _due;

  /// «إلغاء تسديد» (١١ نوفمبر): حال تسديدات الحركات المعروضة وهل يلغي هذا الفاعل — للشركة المفتوحة وحدها (الخادم لا يوجّه
  /// الإلغاء في «كل الشركات»، فقسمٌ يعرض شركةً أخرى بلا زرّ ولا شارة).
  PaymentVoidStatus _voids = PaymentVoidStatus.off;

  /// «لمن السحب» (٢٩ نوفمبر): رقم السحب ⇒ الحوالات التي غطّاها — للشركة المفتوحة وحدها.
  Map<int, TwCover> _covers = const {};
  int _coversGen = 0;

  /// عدّاد طلبات الحال: ردٌّ متأخّرٌ لقائمةٍ سابقة يُهمَل.
  int _voidsGen = 0;

  /// «تصحيح الدفع» (١٠ ديسمبر): حال التفعيلات النقديّة في الحركات وهل يصحّح هذا الفاعل — يصحّح المدير وهو يسوّي؛ للشركة المفتوحة وحدها.
  PayFixStatus _fixes = PayFixStatus.off;
  int _fixGen = 0;

  /// سبب خلوّ السجلّ أو الحركات — إن كان منعاً أو عطلاً لا فراغاً.
  ///
  /// ⚠️ قائمةٌ فارغة تُقرأ «لا شيء»، وهي أحياناً «لم نستطع القراءة».
  /// فكان يظهر «لا تسويات بعد» بجوار عدّادٍ يقول ٤٧ حركة.
  String? _historyMsg, _movesMsg;

  // بطاقة البداية
  int _startMode = 0; // 0 بداية الشهر · 1 بداية اليوم · 2 الآن · 3 تاريخ
  DateTime? _startDate;
  final _openingCtrl = TextEditingController();
  int _opening = 0;
  bool _starting = false;

  // ── معاينة البداية ──────────────────────────────────────────────
  //
  // 🐛 «التصميم يدوخ… ما أعرف شنو أسوّي»: كان المدير يختار تاريخاً ولا
  // يرى أثره إلّا بعد البدء، فيلغي ويعيد حتّى يفهم. فيرى الآن ما سيكون
  // في الصندوق قبل أن يبدأ. (`docs/settlements-prompt.md` §١)
  StartPreview? _preview;
  bool _previewLoading = false;
  String? _previewError;

  /// عدّاد الطلبات: من عاد بغير آخر رقمٍ فردٌّ متأخّرٌ يخصّ اختياراً
  /// سابقاً، فيُهمَل. «بداية الشهر» أثقل من «الآن»، وبلا العدّاد تكتب
  /// أرقامُ الأوّل نفسها تحت تسمية الثاني.
  int _previewGen = 0;

  /// «كل الشركات» (٨ نوفمبر): الشركة المعروضة من [MergedSection] — تُقرأ في build.
  MergedSectionInfo? _section;

  /// الأقسام بشكل التقارير الموحّدة (المالك ٢٢ نوفمبر: «بقى عندك… تسوية الحساب… كمّلهن كلّهن» + «الأقسام الفرعيّة خلّيها مقفولة»):
  /// الحركات وحصص المنفّذين هي الصندوق نفسه فتُفتح، و«سجلّ التسويات» فرعيٌّ مطويّ — وما فُتح أو طُوي يُتذكّر.
  final _folds = RpFolds('settlements', const {'moves': true, 'collectors': true});

  /// بحث «حركات الفترة» — بالخادم على كلّ حركات الحساب الحاليّ (٢٨ نوفمبر؛ كان في المعروض وحده حتى ٥٠٠).
  String _q = '';

  /// «البحث بكلّ التسويات» (٢٨ نوفمبر — المالك على «سجلّ التسويات»: «ماكو بحث هنا»): الخانة فوق السجلّ تبقى ظاهرةً ولو طُوي،
  /// ونتائجها مكان السجلّ حين يُكتب فيها.
  String _gq = '';

  /// يزيد مع كلّ قراءةٍ للحساب — فتُعاد نتائج البحث المعروضة بعد تحديثٍ أو تسوية.
  int _epoch = 0;

  /// مقفلة: شركةٌ موجَّهة لم يفتح الخادم كتابتها (settlements_routed) — لا بداية ولا تسوية ولا إلغاء من هنا.
  /// «كل الصفحات» للموظّف (٩ نوفمبر): وصفحةٌ كتابتها مغلقةٌ له من هنا (غير صفحته الحاليّة) — ولو فتحها الخادم لمالكها.
  bool get _locked =>
      _section != null &&
      _section!.routed &&
      (_cur?.routedWrites != true || MergedOps.writeLockAt(_section!.company?.key) != null);

  bool get _canSettle => (_cur?.canSettle ?? false) && !_locked;

  @override
  void initState() {
    super.initState();
    _load();
    _folds.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _openingCtrl.dispose();
    super.dispose();
  }

  /// شركة القسم من شجرته — قراءاته وكتاباته لها صراحةً (مراجعة 179): لا يأخذ وجهة ما فوقه وهو مخفيٌّ أو مغطّى. null = المفتوحة.
  String? get _companyKey => MergedSection.routeKeyOf(context);

  Future<void> _load() async {
    final key = _companyKey;
    // «رصيد الحوالات» بالتوازي — للمفتوحة، ولشركةٍ معروضة يعرف خادمها «الحوالات» (١١ ديسمبر: للعرض — السحب والكشوف من صفحتها)
    final potsRouted = key != null && TransferPay.routable(key);
    final potsF = key == null
        ? TransferPayApi.pots()
        : potsRouted
            ? TransferPayApi.pots(companyKey: key)
            : Future<TransferPotsData?>.value(null);
    // «كل الشركات» (٢٥ ديسمبر): مستحقّات شركة الشريط أيضاً — للعرض (الصرف من صفحتها)
    final dueF = EmployeeLedgerApi.salaryDue(companyKey: key);
    final r = await CompanyRoute.pin(key, SettlementsApi.current);
    if (!mounted) return;
    final cur = r.data;
    if (cur == null) {
      setState(() {
        _loading = false;
        _error = r.message ?? 'common.load_failed'.tr();
        _errorCode = r.code;
      });
      return;
    }
    var moves = const <BoxMovement>[];
    var more = false;
    String? histMsg, movMsg;
    var history = const <SettlementRecord>[];
    var total = 0;
    if (cur.started) {
      // متوازيان: يبدآن معاً ويُنتظَران بعد ذلك.
      final movesF = CompanyRoute.pin(key, () => SettlementsApi.movements(limit: _movesLimit));
      final historyF = CompanyRoute.pin(key, () => SettlementsApi.list(limit: 50));
      final m = await movesF;
      final h = await historyF;
      if (!mounted) return;
      moves = m.items;
      more = m.hasMore;
      history = h.items;
      total = h.total;
      histMsg = h.message;
      movMsg = m.message;
    }
    final pots = await potsF;
    final due = await dueF;
    if (!mounted) return;
    setState(() {
      _cur = cur;
      _due = due;
      // تعذّرت قراءته هذه المرّة ⇒ يبقى ما كان (لا تختفي البطاقة لحظةً)؛ شركةٌ لا يعرف خادمها «الحوالات» ⇒ لا بطاقة
      _pots = key != null && !potsRouted ? null : (pots ?? _pots);
      _error = null;
      _errorCode = null;
      _loading = false;
      _moves = moves;
      _movesMore = more;
      _history = history;
      _historyTotal = total;
      _historyMsg = histMsg;
      _movesMsg = movMsg;
      _epoch++;
    });
    _loadVoids(moves, key);
    _loadCovers(moves, key);
    _loadFixes(moves, key);
  }

  Future<void> _loadFixes(List<BoxMovement> moves, String? key) async {
    final gen = ++_fixGen;
    final st = await loadSettleFixes(moves, openCompany: key == null);
    if (!mounted || gen != _fixGen) return;
    setState(() => _fixes = st);
  }

  /// زرّ «تصحيح الدفع» على حركة: للشركة المفتوحة، ولتفعيلٍ نقديّ يحمل مشتركه.
  PaymentVoidAction _fixActionFor(BoxMovement m) {
    if (_companyKey != null || (m.subscriber ?? '').isEmpty) return PaymentVoidAction.none;
    return _fixes.actionFor(settleFixActIdOf(m));
  }

  Future<void> _openFix(BoxMovement m) async {
    final id = settleFixActIdOf(m);
    final sub = m.subscriber ?? '';
    if (id == null || sub.isEmpty || _companyKey != null) return;
    final changed = await showPayFixSheet(context, activationId: id, cash: m.amount, subscriber: sub, name: m.subscriberName);
    if (!mounted) return;
    // صُحّح أو حُسم ⇒ الصندوق وحركاته من جديد (نقص بالفرق)؛ وإلّا الحال وحده (قد يكون صار «بانتظار حسم»)
    if (changed == true) {
      await _load();
    } else {
      _loadFixes(_moves, _companyKey);
    }
  }

  Future<void> _loadCovers(List<BoxMovement> moves, String? key) async {
    final gen = ++_coversGen;
    final c = await loadTwCovers(moves, openCompany: key == null);
    if (!mounted || gen != _coversGen) return;
    setState(() => _covers = c);
  }

  /// حال تسديدات [moves] — بلا تسديداتٍ أو لشركةٍ موجَّهة ⇒ مطفأة (لا نداء).
  Future<void> _loadVoids(List<BoxMovement> moves, String? key) async {
    final gen = ++_voidsGen;
    final ids = key != null
        ? const <int>[]
        : [
            for (final m in moves)
              if (m.paymentActivityId != null) m.paymentActivityId!,
          ];
    final st = ids.isEmpty ? PaymentVoidStatus.off : await PaymentVoidsApi.status(ids);
    if (!mounted || gen != _voidsGen) return;
    setState(() => _voids = st);
  }

  /// زرّ «إلغاء التسديد» على حركة: للشركة المفتوحة، ولتسديدٍ يحمل رقم سطره ومشتركه.
  PaymentVoidAction _voidActionFor(BoxMovement m) {
    if (_companyKey != null || (m.subscriber ?? '').isEmpty) return PaymentVoidAction.none;
    return _voids.actionFor(m.paymentActivityId);
  }

  Future<void> _openVoid(BoxMovement m) async {
    final id = m.paymentActivityId;
    final sub = m.subscriber ?? '';
    if (id == null || sub.isEmpty) return;
    final changed = await showPaymentVoidSheet(context, paymentId: id, amount: m.amount, subscriber: sub, name: m.subscriberName);
    if (!mounted) return;
    // أُلغي أو حُسم ⇒ الصندوق وحركاته من جديد؛ وإلّا الحال وحده (قد يكون صار «بانتظار حسم»)
    if (changed == true) {
      await _load();
    } else {
      _loadVoids(_moves, _companyKey);
    }
  }

  Future<void> _moreMoves() async {
    if (_movesLoading || _movesLimit >= 500) return;
    setState(() {
      _movesLoading = true;
      _movesLimit = _movesLimit + 100 > 500 ? 500 : _movesLimit + 100;
    });
    final m = await CompanyRoute.pin(_companyKey, () => SettlementsApi.movements(limit: _movesLimit));
    if (!mounted) return;
    setState(() {
      _moves = m.items;
      _movesMore = m.hasMore;
      _movesLoading = false;
    });
    _loadVoids(m.items, _companyKey);
    _loadCovers(m.items, _companyKey);
    _loadFixes(m.items, _companyKey);
  }

  /// معاينة البداية — طلبٌ لكلّ قيمةٍ جديدة. النتيجة السابقة تبقى
  /// معروضةً **باهتةً** حتّى يصل الردّ، فلا يرتجف الصندوق بين اختيارين.
  Future<void> _loadPreview(String start) async {
    if (start.isEmpty) {
      // «تاريخ آخر» بلا تاريخ: لا شيء يُعرض، والطلب المعلّق يُبطَل برفع
      // العدّاد.
      _previewGen++;
      if (!mounted) return;
      setState(() {
        _preview = null;
        _previewError = null;
        _previewLoading = false;
      });
      return;
    }
    final gen = ++_previewGen;
    setState(() {
      _previewLoading = true;
      _previewError = null;
    });
    final r = await CompanyRoute.pin(_companyKey, () => SettlementsApi.previewStart(start));
    if (!mounted || gen != _previewGen) return;
    setState(() {
      _previewLoading = false;
      // ⚠️ عند الفشل نمحو السابق ولا نُبقيه تحت تاريخٍ جديد: الإبهات
      // وحده لا يقول «هذه أرقام تاريخٍ آخر».
      _preview = r.data;
      _previewError = r.data == null ? r.message : null;
    });
  }

  /// يُستدعى من كلّ ما يغيّر قيمة البداية.
  void _startChanged(CurrentAccount cur) => _loadPreview(_startValue(cur));

  String _ymd(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  /// `now` أو `YYYY-MM-DD` بتوقيت بغداد — كما يقبلها الخادم.
  String _startValue(CurrentAccount cur) {
    switch (_startMode) {
      case 0:
        return cur.monthStart ?? 'now';
      case 1:
        return cur.today ?? 'now';
      case 2:
        return 'now';
      default:
        return _startDate == null ? '' : _ymd(_startDate!);
    }
  }

  Future<void> _pickStartDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate ?? DateTime(now.year, now.month, 1),
      firstDate: DateTime(2025, 1, 1),
      lastDate: now,
      helpText: 'settle.pick_date'.tr(),
      cancelText: 'common.cancel'.tr(),
      confirmText: 'common.confirm'.tr(),
    );
    if (picked != null && mounted) setState(() => _startDate = picked);
  }

  Future<void> _start() async {
    final cur = _cur;
    if (cur == null || _starting) return;
    final start = _startValue(cur);
    if (start.isEmpty) {
      showSheetSnack(context, 'settle.pick_date'.tr(), isError: true);
      return;
    }
    setState(() => _starting = true);
    // «كل الشركات» (٩ نوفمبر — مراجعة 179): صندوق شركة القسم لحظة الضغط، صراحةً (null = المفتوحة)
    final r = await SettlementsApi.open(start: start, openingBalance: _opening, companyKey: _companyKey);
    if (!mounted) return;
    setState(() => _starting = false);
    showSheetSnack(
      context,
      r.ok ? 'settle.started'.tr() : (r.message ?? 'common.load_failed'.tr()),
      isError: !r.ok,
    );
    if (r.ok) _load();
  }

  Future<void> _openSettle() async {
    // شركة القسم لحظة فتح الشيت — تبقى له مهما تبدّل تحته (مانع مراجعة 179)
    final saved = await showSettleSheet(context,
        companyKey: _companyKey, companyName: MergedSection.routedCompanyOf(context)?.name);
    if (!mounted || saved == null) return;
    await _load();
    if (!mounted) return;
    // السند يُفتح بعد التسوية مباشرةً: منه يطبع المدير ويرى ما سُلِّم.
    _openDetail(saved.id);
  }

  /// [search]: فُتح من «البحث بكلّ التسويات» ⇒ حركاته مفتوحةٌ مبحوثةً بالنصّ نفسه.
  Future<void> _openDetail(int id, {String search = ''}) async {
    final cur = _cur;
    final changed = await showSettlementDetailSheet(
      context,
      id: id,
      initialSearch: search,
      headId: (cur != null && cur.started) ? cur.head?.id : null,
      canVoid: (cur?.canVoid ?? false) && !_locked,
      companyKey: _companyKey,
      // تسديدٌ من حركات السند أُلغي ⇒ الحساب الحاليّ يتغيّر الآن
      onMoneyChanged: () {
        if (mounted) _load();
      },
    );
    if (changed == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    _section = MergedSection.of(context);
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            'settle.title'.tr(),
            style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            IconButton(
              onPressed: _load,
              tooltip: 'common.refresh'.tr(),
              icon:
                  Icon(LucideIcons.refreshCw300, size: 18, color: AppColors.textMid),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _footer(),
      body: SafeArea(
        child: Column(
          children: [
            // «كل الشركات»: الشركات ومن تُعرض (والمقفلة بسببها)
            MergedSectionBar(
              lockedText: _locked && _cur != null
                  ? 'merged.section_locked'.trm(args: [_section?.company?.name ?? '—'])
                  : null,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.brandAccent,
                child: _body(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// زرّ الإجراء الأساسي — زرّ النظام نفسه أسفل الشاشة.
  Widget? _footer() {
    final cur = _cur;
    if (cur == null || !_canSettle) return null;
    final Widget bar;
    if (!cur.started) {
      bar = SheetFooterBar(
        label: _startMode == 2
            ? 'settle.start_button_now'.tr()
            : 'settle.start_button_date'.tr(),
        icon: LucideIcons.play300,
        busy: _starting,
        onPressed: _start,
      );
    } else {
      final any = cur.moveCount > 0 || cur.openingBalance != 0;
      bar = SheetFooterBar(
        label: any ? 'settle.settle_now'.tr() : 'settle.nothing_to_settle'.tr(),
        icon: LucideIcons.handCoins300,
        enabled: any,
        onPressed: _openSettle,
      );
    }
    return ColoredBox(
      color: AppColors.surface,
      child: SafeArea(top: false, child: bar),
    );
  }

  Widget _body() {
    final cur = _cur;
    const pad = EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, Sp.huge);
    if (_loading && cur == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 160),
          LookLoading(child: Center(child: CircularProgressIndicator())),
        ],
      );
    }
    if (cur == null) {
      final notInstalled = _errorCode == 'NOT_INSTALLED';
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: pad,
        children: [
          _StateCard(
            icon: notInstalled ? LucideIcons.wallet300 : LucideIcons.circleAlert300,
            text: notInstalled
                ? 'settle.not_installed'.tr()
                : (_error ?? 'common.load_failed'.tr()),
            action: notInstalled
                ? null
                : TextButton(
                    onPressed: _load, child: Text('common.retry'.tr())),
          ),
        ],
      );
    }
    if (!cur.started) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: pad,
        children: [
          if (_canSettle)
            _startCard(cur)
          else
            _StateCard(
                icon: LucideIcons.wallet300, text: 'settle.no_start_perm'.tr()),
        ],
      );
    }
    final head = cur.head;
    final openingLabel = (head == null || head.isOpening)
        ? 'settle.opening_balance'.tr()
        : 'settle.carried_from'.tr(namedArgs: {'n': '${head.number}'});
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: pad,
      children: [
        _BoxCard(cur: cur),
        const SizedBox(height: Sp.sm),
        _BoxKpis(cur: cur),
        // «رصيد الحوالات» (٢٣ نوفمبر): مطفأ بلا رصيد ⇒ لا شيء (الشاشة كما كانت)
        if (_pots != null && !_pots!.hidden) ...[
          const SizedBox(height: Sp.lg),
          if (_companyKey == null)
            TransferPotsCard(
              data: _pots!,
              onWithdraw: (p) async {
                final ok = await showTransferWithdrawSheet(context, p);
                if (ok == true && mounted) _load();
              },
              onVoid: (w) async {
                final ok = await showTransferVoidSheet(context, w);
                if (ok == true && mounted) _load();
              },
            )
          else
            // «كل الشركات»: رصيد حوالات الشركة المعروضة للعرض — السحب وإلغاؤه والكشوف من صفحتها
            TransferPotsCard(
              data: _pots!,
              viewOnlyNote: mergedWord(
                tl('السحب للصندوق وكشف الحوالات من صفحة الشركة — افتح الشركة وحدها.'),
                tl('السحب للصندوق وكشف الحوالات من الصفحة نفسها — انتقل إليها من «صفحاتي».'),
              ),
            ),
        ],
        // «رواتب مستحقّة» (٢٦ نوفمبر): «صرف» صرفيّةٌ تدخل الصندوق فوراً ⇒ الصندوق يُقرأ من جديد
        if (_due?.any ?? false) ...[
          const SizedBox(height: Sp.lg),
          if (_companyKey == null)
            SalaryDueCard(
              due: _due!,
              onPaid: _load,
            )
          else
            // «كل الشركات»: مستحقّات الشركة المعروضة للعرض — كشف الراتب وصرفه من صفحتها
            SalaryDueCard(
              due: _due!,
              payable: false,
              note: mergedWord(
                tl('صرف الرواتب من صفحة الشركة — افتح الشركة وحدها.'),
                tl('صرف الرواتب من الصفحة نفسها — انتقل إليها من «صفحاتي».'),
              ),
            ),
        ],
        if (cur.hasEmployees) ...[
          const SizedBox(height: Sp.lg),
          RpCard(
            key: const ValueKey('settle-collectors'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RpTitle(
                  icon: LucideIcons.users300,
                  title: 'settle.collectors_title'.tr(),
                  tone: RpTone.info,
                  trailing: Text('${cur.collectors.length}', style: AppType.pillBold(color: AppColors.textMid)),
                  fold: _folds.fold('collectors', setState),
                ),
                if (_folds.open('collectors')) ...[
                  const SizedBox(height: Sp.sm),
                  CollectorsList(collectors: cur.collectors, bare: true),
                  const SizedBox(height: Sp.x6),
                  Text('settle.collectors_hint'.tr(), style: AppType.micro(color: AppColors.textMid)),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: Sp.lg),
        _movesCard(cur, openingLabel),
        const SizedBox(height: Sp.lg),
        _historyCard(),
      ],
    );
  }

  /// «حركات الفترة» ببطاقة التقارير الموحّدة: العنوان وعددها، البحث، ثمّ الحركات تحت أيّامها بوقتها «7:34 مساءً» — وزرّ إلغاء
  /// التسديد بمكانه. «عرض المزيد» والمُرحَّل في آخرها كما كانا.
  Widget _movesCard(CurrentAccount cur, String openingLabel) {
    final open = _folds.open('moves');
    final q = _q.trim();
    final groups = <({String day, List<BoxMovement> rows})>[];
    for (final m in q.isEmpty ? _moves : const <BoxMovement>[]) {
      final at = m.createdAt?.toLocal();
      final day = at == null ? '—' : iqDateOf(at);
      if (groups.isEmpty || groups.last.day != day) {
        groups.add((day: day, rows: [m]));
      } else {
        groups.last.rows.add(m);
      }
    }
    return RpCard(
      key: const ValueKey('settle-moves'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, Sp.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(
            icon: LucideIcons.listOrdered300,
            title: 'settle.movements_title'.tr(),
            tone: RpTone.neutral,
            trailing: Text(tl('{0} حركة', [formatIQD(cur.moveCount)]), style: AppType.pillBold(color: AppColors.textMid)),
            fold: _folds.fold('moves', setState),
          ),
          if (!open && q.isNotEmpty) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('البحث: «{0}»', [q]), style: AppType.micro(color: AppColors.warningOnSoft), maxLines: 2),
          ],
          // «سحب حركات التسوية» (٦ ديسمبر): حركات الفترة كاملةً بملفّ التقارير (PDF · Excel · واتساب) قبل التسوية — كلّها لا المعروض
          if (open && cur.moveCount > 0) ...[
            const SizedBox(height: Sp.md),
            SettleMovesExportBar(key: const ValueKey('settle-export'), current: cur, companyKey: _companyKey),
          ],
          if (open) ...[
            const SizedBox(height: Sp.md),
            SettleSearchField(
              key: const ValueKey('settle-search-box'),
              fieldKey: const ValueKey('settle-search'),
              hint: settleScopedHint,
              shortHint: settleScopedHintShort,
              initial: _q,
              onQuery: (v) => setState(() => _q = v),
            ),
            // البحث بالخادم على كلّ حركات الحساب الحاليّ (لا المعروض) — مكان القائمة حتى يُمسح
            if (q.isNotEmpty) ...[
              const SizedBox(height: Sp.sm),
              SettleSearchView(key: ValueKey('settle-search-current-$_epoch'), q: q, scope: 'current', companyKey: _companyKey),
            ] else if (_moves.isEmpty && cur.openingBalance == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Sp.lg),
                child: Text(
                  _movesMsg ?? 'settle.no_movements'.tr(),
                  textAlign: TextAlign.center,
                  style: _movesMsg == null ? AppType.muted() : AppType.muted(color: AppTone.danger.fill),
                ),
              ),
            for (final g in groups) ...[
              const SizedBox(height: Sp.sm),
              RpDayHead(day: RpDay(date: g.day, count: g.rows.length, sum: null, rows: const [])),
              for (var i = 0; i < g.rows.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
                MovementTile(
                  m: g.rows[i],
                  grouped: true,
                  voided: _companyKey == null ? _voids.of(g.rows[i].paymentActivityId) : null,
                  cover: _companyKey == null ? twCoverFor(_covers, g.rows[i]) : null,
                  voidAction: _voidActionFor(g.rows[i]),
                  onVoid: () => _openVoid(g.rows[i]),
                  fixed: _companyKey == null ? _fixes.of(settleFixActIdOf(g.rows[i])) : null,
                  fixAction: _fixActionFor(g.rows[i]),
                  onFix: () => _openFix(g.rows[i]),
                ),
              ],
            ],
            if (q.isEmpty && _movesMore)
              Padding(
                padding: const EdgeInsets.only(top: Sp.sm),
                child: Center(
                  child: _movesLimit >= 500
                      ? Text(
                          'settle.moves_truncated'.tr(),
                          style: AppType.muted(),
                          textAlign: TextAlign.center,
                        )
                      : TextButton(
                          onPressed: _movesLoading ? null : _moreMoves,
                          child: Text('settle.show_more'.tr()),
                        ),
                ),
              )
            else if (cur.openingBalance != 0 && q.isEmpty) ...[
              const SizedBox(height: Sp.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(R.sm),
                child: OpeningTile(label: openingLabel, amount: cur.openingBalance),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// «سجلّ التسويات» — قسمٌ فرعيّ مطويّ أوّل مرّة؛ كلّ سندٍ بلمسة.
  Widget _historyCard() {
    final open = _folds.open('history');
    return RpCard(
      key: const ValueKey('settle-history'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(
            icon: LucideIcons.archive300,
            title: 'settle.history_title'.tr(),
            tone: RpTone.brand,
            trailing: _historyTotal > 0 ? Text('$_historyTotal', style: AppType.pillBold(color: AppColors.textMid)) : null,
            fold: _folds.fold('history', setState),
          ),
          const SizedBox(height: Sp.sm),
          SettleSearchField(
            key: const ValueKey('settle-gsearch-box'),
            fieldKey: const ValueKey('settle-gsearch'),
            hint: settleSearchHint,
            shortHint: settleSearchHintShort,
            initial: _gq,
            onQuery: (v) => setState(() => _gq = v),
          ),
          if (_gq.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            SettleSearchView(
              key: ValueKey('settle-gsearch-view-$_epoch'),
              q: _gq,
              scope: 'all',
              companyKey: _companyKey,
              onOpen: (id) => _openDetail(id, search: _gq),
            ),
          ] else if (open) ...[
            const SizedBox(height: Sp.sm),
            if (_history.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Sp.md),
                // السبب إن وُجد، وإلّا فهو فراغٌ حقيقيّ.
                child: Text(
                  _historyMsg ?? 'settle.history_empty'.tr(),
                  style: _historyMsg == null ? AppType.muted() : AppType.muted(color: AppTone.danger.fill),
                ),
              )
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(R.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final r in _history) _HistoryTile(record: r, onTap: () => _openDetail(r.id))],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _startCard(CurrentAccount cur) {
    final start = _startValue(cur);
    final String hint;
    if (_startMode == 2) {
      hint = 'settle.start_hint_now'.tr();
    } else if (start.isEmpty) {
      hint = 'settle.pick_date'.tr();
    } else {
      hint = 'settle.start_hint_date'.tr(namedArgs: {'date': start});
    }
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: H.iconBox,
                height: H.iconBox,
                decoration: BoxDecoration(
                  color: AppTone.brand.softBg,
                  borderRadius: BorderRadius.circular(R.icon),
                ),
                child: Icon(LucideIcons.wallet300,
                    size: 20, color: AppTone.brand.fill),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'settle.start_title'.tr(),
                      style: AppType.cardTitleBold(color: AppColors.textHi),
                    ),
                    const SizedBox(height: Sp.xs),
                    Text(
                      'settle.start_body'.tr(),
                      style: AppType.body(color: AppColors.textMid)
                          .copyWith(height: 1.6),
                    ),
                    const SizedBox(height: Sp.sm),
                    for (var i = 1; i <= 3; i++) ...[
                      if (i > 1) const SizedBox(height: Sp.xs),
                      _StepLine(n: i, text: 'settle.start_step$i'.tr()),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.xl),
          SheetSection(
            label: 'settle.start_from'.tr(),
            footnote: hint,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSegmented(
                  labels: [
                    'settle.start_month'.tr(),
                    'settle.start_today'.tr(),
                    'settle.start_now'.tr(),
                  ],
                  selectedIndex: _startMode < 3 ? _startMode : -1,
                  onSelect: (i) {
                    setState(() => _startMode = i);
                    _startChanged(cur);
                  },
                ),
                const SizedBox(height: Sp.sm),
                // الشريحة بعرض نصّها لا بعرض العمود الممدود.
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SheetQuickChip(
                    label: _startDate == null
                        ? 'settle.start_date'.tr()
                        : 'settle.start_date_value'
                            .tr(namedArgs: {'date': _ymd(_startDate!)}),
                    icon: LucideIcons.calendar300,
                    selected: _startMode == 3,
                    onTap: () async {
                      setState(() => _startMode = 3);
                      await _pickStartDate();
                      if (!mounted) return;
                      _startChanged(cur);
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          _previewBox(),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'settle.opening_label'.tr(),
            footnote: 'settle.opening_hint'.tr(),
            child: SheetBox(
              padding:
                  const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 12),
              child: AmountTextField(
                controller: _openingCtrl,
                currency: kCurrencyCode,
                onValue: (v) => setState(() => _opening = v),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ما سيكون في الصندوق لو بدأ الحساب من القيمة المختارة الآن.
  ///
  /// ⚠️ **الرصيد الافتتاحيّ يُجمَع هنا لا في الخادم.** `expected` من
  /// `preview-start` **بلا** الرصيد، لأنّه لم يُحفَظ بعدُ — يكتبه
  /// المستخدم في الحقل أسفل هذا الصندوق. فالمجموع يتحرّك مع الحقل بلا
  /// طلبٍ جديد، ولا يُجمَع مرّتين. (`docs/settlements-prompt.md` §٣)
  Widget _previewBox() {
    final p = _preview;
    final err = _previewError;

    final Widget body;
    if (err != null) {
      body = Text(err,
          style: AppType.micro(color: AppTone.danger.fill), maxLines: 3);
    } else if (p == null) {
      body = Text(
        _previewLoading
            ? 'settle.preview_loading'.tr()
            : 'settle.preview_pick'.tr(),
        style: AppType.micro(color: AppColors.textLow),
        maxLines: 2,
      );
    } else if (p.moveCount == 0 && _opening == 0) {
      body = Text('settle.preview_empty'.tr(),
          style: AppType.micro(color: AppColors.textLow), maxLines: 3);
    } else {
      final total = p.expected + _opening;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'settle.preview_title'.tr(namedArgs: {'from': iso(p.start)}),
            style: AppType.micro(color: AppColors.textLow),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: Sp.xs),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                settleMoney(total),
                style: AppType.cardTitleBold(
                  color: total < 0 ? AppTone.danger.fill : AppColors.textHi,
                ),
              ),
            ),
          ),
          const SizedBox(height: Sp.sm),
          if (p.cashActivations.sum != 0)
            _Line(
              label: 'settle.cash_activations'.tr(),
              value: '+${formatIQD(p.cashActivations.sum)}',
            ),
          if (p.debtPayments.sum != 0)
            _Line(
              label: 'settle.debt_payments'.tr(),
              value: '+${formatIQD(p.debtPayments.sum)}',
            ),
          if (p.salesCash.sum != 0)
            _Line(
              label: 'settle.sales_cash'.tr(),
              value: '${p.salesCash.sum < 0 ? '−' : '+'}${formatIQD(p.salesCash.sum)}',
            ),
          if (p.expenses.sum != 0)
            _Line(
              label: 'settle.expenses'.tr(),
              value: '−${formatIQD(p.expenses.sum)}',
            ),
          if (p.goodsPurchases.sum != 0)
            _Line(
              label: goodsBoxLine(p.goodsPurchases).label,
              value: goodsBoxLine(p.goodsPurchases).value,
            ),
          if (p.employeeMoves.count > 0)
            _Line(
              label: employeeBoxLine(p.employeeMoves).label,
              value: employeeBoxLine(p.employeeMoves).value,
            ),
          // «سحب من الحوالات» (٢٣ نوفمبر): زين كاش/ماستر/أخرى ⇒ الصندوق
          if (p.transferWithdrawals.count > 0)
            _Line(
              label: transferBoxLine(p.transferWithdrawals).label,
              value: transferBoxLine(p.transferWithdrawals).value,
            ),
          if (p.managerMoves.count > 0)
            _Line(
              label: managerBoxLine(p.managerMoves).label,
              value: managerBoxLine(p.managerMoves).value,
            ),
          if (_opening != 0)
            _Line(
              label: 'settle.opening_label'.tr(),
              value: '+${formatIQD(_opening)}',
            ),
        ],
      );
    }

    return SheetBox(
      background: AppColors.surfaceSunken,
      child: AnimatedOpacity(
        // النتيجة السابقة تبقى باهتةً حتّى يصل الردّ، فلا يرتجف الصندوق.
        opacity: _previewLoading && p != null ? 0.45 : 1,
        duration: const Duration(milliseconds: 150),
        child: Align(alignment: AlignmentDirectional.centerStart, child: body),
      ),
    );
  }
}

/// خطوةٌ مرقّمة في شرح البداية.
class _StepLine extends StatelessWidget {
  const _StepLine({required this.n, required this.text});
  final int n;
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ⚠️ `shape: circle` لا `BorderRadius.circular(n)`: الرقم الخامّ
        // يسقط في `design_scales_test`، و`H.checkbox` (٢٠) أقرب توكنٍ
        // لدائرة رقمٍ صغيرة.
        Container(
          width: H.checkbox,
          height: H.checkbox,
          decoration: BoxDecoration(
            color: AppTone.brand.softBg,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text('$n', style: AppType.micro(color: AppTone.brand.fill)),
        ),
        const SizedBox(width: Sp.sm),
        // ⚠️ الدائرة `Container` فيَعُدّها حارس `flex_text_guard_test`
        // جاراً ثابتاً، فالنصّ يحتاج `maxLines` و`ellipsis`.
        Expanded(
          child: Text(
            text,
            style:
                AppType.micro(color: AppColors.textMid).copyWith(height: 1.5),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// «في الصندوق الآن» — البطاقة الكبرى بشكل التقارير الموحّدة (RpHeroKpi): المبلغ بإشارته ومنذ متى، والتنبيه أعلاها
/// (المالك ٢٤ أكتوبر: «التنبيه يكون بالاعلى»). تفصيله بطاقاتٌ تحتها ([_BoxKpis]).
class _BoxCard extends StatelessWidget {
  const _BoxCard({required this.cur});
  final CurrentAccount cur;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final head = cur.head;
    final when = settleWhen(cur.periodStart, weekday: true, clock12: true);
    final since = (head == null || head.isOpening)
        ? 'settle.since_opening'.tr(namedArgs: {'when': when})
        : 'settle.since_settlement'
            .tr(namedArgs: {'n': '${head.number}', 'when': when});
    final negative = cur.expected < 0;
    final tone = negative ? RpTone.loss : RpTone.brand;
    return RpCard(
      key: const ValueKey('settle-box'),
      tint: tone.fg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (negative)
            _Note(
              tone: AppTone.danger,
              icon: LucideIcons.triangleAlert300,
              text: 'settle.negative_warning'.tr(),
            ),
          if (cur.newDebts.sum > 0)
            _Note(
              tone: AppTone.neutral,
              icon: LucideIcons.info300,
              text: 'settle.new_debts_info'.tr(namedArgs: {
                'amt': settleMoney(cur.newDebts.sum),
                'n': '${cur.newDebts.count}',
              }),
            ),
          Row(
            children: [
              RpIconBox(icon: LucideIcons.wallet300, tone: tone, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('settle.in_box_now'.tr(), style: AppType.label(color: AppColors.textMid), maxLines: 1),
                    // يصغر ولا يُقصّ، وبإشارته (rpMoney لا يُسقط «−»)
                    RpFitText(rpMoney(cur.expected), style: AppType.amount(color: negative ? AppColors.error : AppColors.textHi)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.xs),
          Text(since, style: AppType.micro(color: AppColors.textMid), maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

/// تفصيل الصندوق ببطاقات التقارير الموحّدة — كلّ بندٍ بلونه (الداخل أخضر والخارج أحمر) وعدده تحته؛ يُعرض البند حين يوجد في
/// الفترة كما كان (المبيعات وشراء المواد وحركات الموظفين).
class _BoxKpis extends StatelessWidget {
  const _BoxKpis({required this.cur});
  final CurrentAccount cur;

  @override
  Widget build(BuildContext context) {
    final head = cur.head;
    // البطاقات نفسها برأس ملفّ الحركات (settle_moves_export.dart) — دالّةٌ مشتركة فلا يفترقان
    final kpis = settleBoxKpis(
      opening: cur.openingBalance,
      openingIsStart: head == null || head.isOpening,
      cash: cur.cashActivations,
      payments: cur.debtPayments,
      sales: cur.salesCash,
      expenses: cur.expenses,
      goods: cur.goodsPurchases,
      employees: cur.employeeMoves,
      transfers: cur.transferWithdrawals,
      managers: cur.managerMoves,
    );
    return RpKpiGrid(kpis: kpis, compareWith: '', keyPrefix: 'settle-kpi-');
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.x6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: AppType.body(color: AppColors.textLabel),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: Sp.sm),
          Text(
            value,
            textDirection: TextDirection.ltr,
            style: AppType.bodyBold(color: AppColors.textHi),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.tone, required this.icon, required this.text});
  final AppTone tone;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.md),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
      decoration: BoxDecoration(
        color: tone.softBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: tone.softBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 15, color: tone.fill)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              text,
              style: AppType.body(color: tone.onSoft).copyWith(height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.record, required this.onTap});
  final SettlementRecord record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = record;
    final tone = r.isOpening ? AppTone.neutral : AppTone.brand;
    final title = r.isOpening
        ? 'settle.opening_title'.tr()
        : 'settle.settlement_n'.tr(namedArgs: {'n': '${r.number}'});
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(color: AppColors.divider, width: 0.5)),
          ),
          child: Opacity(
            opacity: r.isVoided ? 0.6 : 1.0,
            child: Row(
              children: [
                Container(
                  width: H.iconBox,
                  height: H.iconBox,
                  decoration: BoxDecoration(
                    color: tone.softBg,
                    borderRadius: BorderRadius.circular(R.icon),
                  ),
                  child: Center(
                    child: r.isOpening
                        ? Icon(LucideIcons.play300, size: 16, color: tone.fill)
                        : Text(
                            '#${r.number}',
                            textDirection: TextDirection.ltr,
                            style: AppType.labelBold(color: tone.onSoft),
                          ),
                  ),
                ),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: AppType.bodyStrong(color: AppColors.textHi)
                                  .copyWith(
                                decoration: r.isVoided
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (r.isVoided) ...[
                            const SizedBox(width: Sp.x6),
                            ToneChip(
                              label: 'settle.voided'.tr(),
                              tone: AppTone.danger,
                              dense: true,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: Sp.xxs),
                      Text(
                        settleWhen(r.cutAt, weekday: true, clock12: true),
                        style: AppType.muted(),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Sp.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      settleMoney(r.isOpening ? r.openingBalance : r.received),
                      textDirection: TextDirection.ltr,
                      style: AppType.bodyBold(color: AppColors.textHi),
                    ),
                    if (!r.isOpening && r.carried != 0)
                      Text(
                        'settle.carried_short'
                            .tr(namedArgs: {'amt': settleMoney(r.carried)}),
                        style: AppType.muted(),
                      ),
                  ],
                ),
                const SizedBox(width: Sp.xs),
                Icon(tlChevronFwd,
                    size: 16, color: AppColors.textLow),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StateCard extends StatelessWidget {
  const _StateCard({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.all(Sp.huge),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        children: [
          Icon(icon, size: 36, color: AppColors.textLow),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppType.body(color: AppColors.textMid).copyWith(height: 1.6),
          ),
          if (action != null) ...[const SizedBox(height: Sp.sm), action!],
        ],
      ),
    );
  }
}
