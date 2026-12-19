import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/merged_dashboard_api.dart';
import '../../api/portal_store_api.dart';
import '../../api/account_api.dart';
import '../../api/sales_api.dart';
import '../../core/platform/desktop_layout.dart';
import '../../core/util/ar_date.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/merged_company.dart';
import '../../services/active_company.dart';
import '../../services/merged_mode.dart';
import '../../services/permissions_service.dart';
import '../../services/print_prefs.dart';
import '../../services/sale_print.dart';
import '../../services/subscriber_events.dart';
import '../../services/transfer_pay.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_company_strip.dart';
import '../../widgets/paid_via_picker.dart';
import '../../services/op_date.dart';
import '../../api/op_date_api.dart';
import '../../widgets/op_date_picker.dart';
import '../desktop/desk_widgets.dart';
import '../reports/v2/report_kit.dart';
import '../reports/v2/report_period.dart';
import '../reports/v2/report_prefs.dart';
import '../reports/v2/report_sheets.dart';
import '../reports/widgets/report_permission_gate.dart';
import '../../core/widgets/print_feedback.dart';
import '../../services/merged_text.dart';
import '../portal_settings/widgets/package_image.dart';
import '../renew/renew_widgets.dart' show openTransferImageViewer;
import '../../services/employee_visibility.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import '../../services/barcode_scanner.dart';
import '../../services/label_print.dart';
import '../../services/receipt_service.dart';
import '../../services/sale_categories.dart';
import 'camera_scan.dart';
import 'label_preview.dart';

part 'store_tab.dart';
part 'sales_catalog.dart';

/// «المبيعات» (٢٣ أكتوبر) — `/api/v2/sales/*` (الخادم server/sales.js، الويب
/// pages/Sales.tsx). المالك: «وكيل انترنت عنده مواد يبيعها ويعرف شكد سعرها
/// يسعره وشكد يبيعها وربح الها».
///
/// تبويبان: «المبيعات» (الفترة، الربح، الإلغاء والحسم) و«الموادّ والمخزون»
/// (الشراء، الجرد، الحركات). البيع نقداً يدخل الصندوق والمحصَّل، وعلى دين
/// المشترك عبر مسار إضافة الدين نفسه بالخادم. الكلفة المتوسّطة يحسبها الخادم
/// لحظة البيع — الشاشة تعرض تقديرها فقط. المفاتيح `sales.view/sell/items/void`
/// — ما لا يملكه الموظّف يبقى بمكانه مقفلاً.
///
/// «كل الشركات» (٨ نوفمبر — المالك: «قسم المبيعات هم من ضمن الاقسام المدموجه هم اريد»): شريط الشركات أعلى القسم؛
/// «الكل» مجموع الفترة وبطاقةٌ لكلّ شركة (مبيعاتها وربحها ومخزونها)، والضغط على شركةٍ يعرض مبيعاتها وموادّها في
/// مكانها — كلّ نداءٍ يحمل شركتها صراحةً ([_SalesScreenState._co]؛ لا وجهة مشتركة — مراجعة 179)، وكلّ شيتٍ يأخذها لحظة فتحه.
/// البيع والمخزون والإلغاء لها حين يفتحها الخادم (routed_writes)، وإلّا أزرارها مقفلةٌ بسببها.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key, this.openStore = false});

  /// فُتحت من إشعار «طلب شراء من المتجر» ([openStoreOrderPush]) ⇒ على «المتجر» حين يظهر.
  final bool openStore;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final _search = TextEditingController();
  int _tab = 0;
  /// الفترة بشريط التقارير الموحّدة (المالك ٢٢ نوفمبر: «ذني القسمين هم يحتاج ترتّب التصميم مالتهم» + «الفلاتر والشهر… سطر واحد»): تسع
  /// فتراتٍ جاهزة + مخصّصة من ورقة الفلاتر، وتُتذكّر — بدل صفّي الشرائح وشريط التاريخ.
  RpRange _range = RpRange.of(RpPreset.thisMonth, now: DateTime.now());
  static const _prefsId = 'sales';
  bool _showInactive = false;

  SaleItemsPage? _items;
  SalesPage? _sales;

  // ─── «الأفرع» (١٩ ديسمبر — sales_catalog.dart) ───
  /// شجرة الأفرع — null حين لا تُتاح (خادمٌ أقدم أو تعذّرت) ⇒ الموادّ كما كانت بلا أفرع.
  SaleCategoriesPage? _cats;

  /// الفرع المفتوح بالتصفّح (null = «كلّ الموادّ»).
  int? _cat;

  // ─── «المخزن المشترك» (٢٠ ديسمبر — sales_catalog.dart _PoolBanner/_SalesPoolSheet) ───
  /// حساب المالك مفعّلٌ له المخزن: صفحاته ومخزنه — null للموظّف، وفي «كل الشركات» الموجَّه، أو مطفأ/تعذّر (لا زرّ؛ اللافتة من القائمة).
  SalesPoolAccount? _poolAcct;

  /// «الترتيب بالنقر» (المرحلة ٤ — كالموقع): البيوع بـ«التاريخ» الأحدث كما كانت (مجمّعةً يوماً بيوم)، وغيره قائمةٌ واحدة على الفترة
  /// كلّها — المقصوصة (أحدث ٣٠٠) تُجلب كاملةً حتى ١٠٠٠ ([_salesFull]) — والتاريخ على كلّ سطر؛ والموادّ بثلاث نقرات.
  OrderValue _saleSort = saleSortDefault;
  OrderValue? _itemSort;
  SalesPage? _salesFull;
  bool _fullLoading = false;

  /// حالة تسديد المبيعات على الدين الظاهرة (بعد القائمة) — بلاها «على الدين» كما كان.
  Map<int, SaleDebtStatus> _debts = const {};

  /// قُرئت حالات كلّ المبيعات على الدين بالفترة (بلا سقفٍ ولا قائمةٍ مقصوصة) ⇒ يُعرض «الباقي» تحت «بيع بالدين».
  bool _debtsComplete = false;

  /// تغييرٌ صدر من هذه الشاشة نفسها ([_after]) — تحديثه بيدها، فلا يُعاد الجلب مرّتين.
  bool _selfChange = false;
  String? _itemsError;
  String? _salesError;
  bool _loadingItems = true;
  bool _loadingSales = true;

  // ─── «كل الشركات» ───
  /// مدير الجلسة المفتوحة — شركتها يُباع منها كما كان، وغيرها للعرض.
  String? _openAdmin;

  /// «الكل»: مبيعات كلّ شركةٍ وموادّها بالفترة — null حتى تُقرأ.
  List<_CoSales>? _overview;
  bool _loadingOverview = false;

  /// جيل النطاق (الوضع/الشركة): ردٌّ وصل بعد التبديل لا يُعرض. [_ovSeq] لجلبات «الكل» المتداخلة (تغيير الفترة).
  int _gen = 0;
  int _ovSeq = 0;

  /// آخر جلبٍ لقائمة المبيعات — الأقدم منه يُهمل.
  int _salesSeq = 0;

  /// بحث بطاقة البيوع (الزبون، يوزره، المادّة، رقم البيع) — على القائمة المقروءة.
  String _saleQ = '';

  /// الشركة التي تعرض الشاشة بياناتها (null = المفتوحة أو الوضع العاديّ).
  String? _shownKey;

  // ─── «المتجر» (٢٣ نوفمبر — store_tab.dart) ───
  /// متجر الصفحة المفتوحة — null حتى يُقرأ، أو حين لا يُعرض (شركةٌ موجَّهة أو «الكل»).
  StoreView? _store;
  int _storeSeq = 0;

  /// شركة المتجر المعروض الآن (مفتاحها، وnull للمفتوحة) — تبدّلها يمحوه حتى يصل متجر الجديدة.
  String? _storeFor;

  /// يتغيّر بالتحديث وبعد كلّ بيعٍ من طلب ⇒ التبويب يقرأ طلباته.
  int _storeTick = 0;

  /// [SalesScreen.openStore] يُطبَّق مرّةً حين يظهر التبويب.
  late bool _openStorePending = widget.openStore;

  @override
  void initState() {
    super.initState();
    unawaited(RpPrefs.load(_prefsId, now: DateTime.now()).then((f) {
      if (!mounted || f.range.key == _range.key) return;
      setState(() => _range = f.range);
      if (Perms.has('sales.view')) unawaited(_refresh());
    }));
    unawaited(OrderPrefs.load(OrderPrefs.listKey('sales'), saleSort, saleSortDefault).then((v) {
      if (!mounted || v == _saleSort) return;
      setState(() => _saleSort = v);
      unawaited(_loadFullSales());
    }));
    unawaited(OrderPrefs.loadTri(OrderPrefs.listKey('sales-items'), itemSort).then((v) {
      if (mounted && v != null) setState(() => _itemSort = v);
    }));
    if (Perms.has('sales.view')) {
      if (MergedMode.active.value) {
        _loadingOverview = true;
        unawaited(_initMerged());
      } else {
        _loadItems();
        _loadSales();
        unawaited(_loadStore());
      }
    } else {
      _loadingItems = false;
      _loadingSales = false;
    }
    // تسديد دين مشترك (أو أيّ عمليّة عليه) من صفحته والشاشة مفتوحة تحتها ⇒ حالة بيعه («مسدّد») تُقرأ من جديد.
    SubscriberEvents.dataChanged.addListener(_onDataChanged);
    MergedMode.active.addListener(_onScope);
    MergedMode.focus.addListener(_onScope);
  }

  @override
  void dispose() {
    SubscriberEvents.dataChanged.removeListener(_onDataChanged);
    MergedMode.active.removeListener(_onScope);
    MergedMode.focus.removeListener(_onScope);
    _search.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted || _selfChange || !Perms.has('sales.view')) return;
    if (_overviewMode) {
      unawaited(_loadOverview());
      return;
    }
    _loadSales();
  }

  // ─────────────────────── «كل الشركات» ───────────────────────
  bool get _merged => MergedMode.active.value;

  /// «الكل»: ملخّص الشركات بدل قوائم شركةٍ واحدة.
  bool get _overviewMode => _merged && MergedMode.focused == null;

  bool _isOpen(MergedCompany c) => (_openAdmin ?? '').isNotEmpty && c.adminId == _openAdmin;

  /// شركةٌ غير المفتوحة معروضة: طلبات القسم كلّها لها — صراحةً ([_co]).
  MergedCompany? get _routedCompany {
    if (!_merged) return null;
    final f = MergedMode.focused;
    return f == null || _isOpen(f) ? null : f;
  }

  /// الخطوة ٢ (٨ نوفمبر): الخادم يقبل البيع والمخزون والإلغاء لها من هنا — routed_writes في ردّ قائمتها (المفتاح sales_routed).
  /// قبل وصول الردّ أو بخادمٍ أقدم ⇒ false (مقفلة حتى يقول الخادم نعم).
  /// «كل الصفحات» للموظّف (٩ نوفمبر): وصفحته الحاليّة وحدها تُكتب من هنا — غيرها للعرض ولو فتحها الخادم لمالكها.
  bool get _routedWritable =>
      (_sales?.routedWrites ?? _items?.routedWrites) == true && MergedOps.writeLockAt(_routedCompany?.key) == null;

  /// شركةٌ معروضةٌ للعرض وحده: موجَّهةٌ ولم يفتح الخادم كتابتها — الأزرار مقفلةٌ بسببها.
  MergedCompany? get _readOnlyCompany {
    final c = _routedCompany;
    return c == null || _routedWritable ? null : c;
  }

  String _lockText(MergedCompany c) => 'sales.merged_readonly'.trm(args: [c.name]);

  Future<void> _initMerged() async {
    // لا تُعرف المفتوحة ⇒ null ⇒ كلّ شركةٍ للعرض (لا بيع لشركةٍ غير مؤكَّدة). الموظّف: صفحته الحاليّة (MergedMode.openAdminId).
    _openAdmin = await MergedMode.openAdminId();
    if (!mounted) return;
    _applyScope();
  }

  void _onScope() {
    if (!mounted || !Perms.has('sales.view')) return;
    _applyScope();
  }

  /// النطاق تغيّر (دخول الوضع أو خروجه، أو الشركة المختارة): وجهة طلبات القسم ثمّ الجلب من جديد.
  void _applyScope() {
    final key = _routedCompany?.key;
    _gen++;
    // «المتجر» لشركة القسم الآن (المفتوحة أو المعروضة بمفتاحها)، ويُخفى في «الكل»
    unawaited(_loadStore());
    if (_overviewMode) {
      setState(() => _loadingOverview = _overview == null);
      unawaited(_loadOverview());
      return;
    }
    // «كل الصفحات» للموظّف: الصفحة المختارة بلا sales.view بخريطتها ⇒ لا طلب، والسبب باسمها مكان القوائم
    final routed = _routedCompany;
    if (routed != null && MergedMode.pagePerm(routed.key, 'sales.view') == false) {
      final why = '«${routed.name}»: ${MergedMode.noAccess('مبيعاتها')}';
      setState(() {
        _shownKey = key;
        _items = null;
        _sales = null;
        _debts = const {};
        _debtsComplete = false;
        _itemsError = why;
        _salesError = why;
        _loadingItems = false;
        _loadingSales = false;
      });
      return;
    }
    setState(() {
      if (key != _shownKey) {
        // شركةٌ أخرى: لا تبقى أرقام سابقتها تحت اسمها حتى يصل ردّها.
        _shownKey = key;
        _items = null;
        _cats = null;
        _cat = null;
        _sales = null;
        _debts = const {};
        _debtsComplete = false;
        _itemsError = null;
        _salesError = null;
        _loadingItems = true;
        _loadingSales = true;
      }
    });
    _loadItems();
    _loadSales();
  }

  /// «الكل»: مبيعات كلّ شركةٍ وموادّها بالفترة — ثلاثٌ معاً على الأكثر.
  Future<void> _loadOverview() async {
    final gen = _gen;
    final seq = ++_ovSeq;
    final from = _day(_range.from);
    final to = _day(_range.to);
    final cs = MergedDashboardApi.countable();
    final out = List<_CoSales?>.filled(cs.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < cs.length) {
        final i = next++;
        out[i] = await _loadCompany(cs[i], from, to);
      }
    }

    await Future.wait([for (var w = 0; w < 3 && w < cs.length; w++) worker()]);
    if (!mounted || gen != _gen || seq != _ovSeq) return;
    setState(() {
      _overview = out.whereType<_CoSales>().toList();
      _loadingOverview = false;
    });
  }

  /// شركةٌ واحدة: المفتوحة كما هي، وغيرها موجَّهٌ لها (قراءةٌ وحدها).
  Future<_CoSales> _loadCompany(MergedCompany c, String from, String to) async {
    final open = _isOpen(c);
    // «كل الصفحات» للموظّف: صفحةٌ بلا sales.view بخريطتها ⇒ لا طلب، وبطاقتها تقول لماذا ولا تُجمع
    if (MergedMode.pagePerm(c.key, 'sales.view') == false) {
      return _CoSales(company: c, open: open, error: MergedMode.noAccess(tl('مبيعاتها')));
    }
    try {
      final key = open ? null : c.key;
      final (s, it) = await (SalesApi.list(from: from, to: to, companyKey: key), SalesApi.items(companyKey: key)).wait;
      return _CoSales(
        company: c,
        open: open,
        sales: s.page,
        items: it.page,
        error: s.page == null ? (s.error ?? 'sales.load_failed'.tr()) : null,
      );
    } catch (_) {
      return _CoSales(company: c, open: open, error: 'sales.load_failed'.tr());
    }
  }

  /// «الكل»: مجموع الفترة، ثمّ بطاقةٌ لكلّ شركة — الضغط يعرضها وحدها. شركةٌ لم تُقرأ تُسمّى ولا تُجمع صفراً.
  List<Widget> _overviewContent() {
    final parts = _overview;
    final rangeBar = RpHeader(period: RpPeriod(name: _range.name, range: _range.rangeText), onPeriod: _pickRange);
    if (parts == null) {
      return [
        rangeBar,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: LookLoading(child: Center(child: CircularProgressIndicator())),
        ),
      ];
    }
    final read = [for (final p in parts) if (p.sales != null) p.sales!.totals];
    final failed = [for (final p in parts) if (p.sales == null) p.company.name];
    num sum(num Function(SalesTotals t) f) => read.fold<num>(0, (a, t) => a + f(t));
    final count = read.fold<int>(0, (a, t) => a + t.count);
    final profit = sum((t) => t.profit);
    return [
      rangeBar,
      const SizedBox(height: Sp.md),
      ..._kpiRows([
        _Kpi(
          icon: LucideIcons.shoppingCart300,
          label: 'sales.kpi_revenue'.tr(),
          value: _money(sum((t) => t.revenue)),
          sub: 'sales.count_n'.tr(namedArgs: {'n': '$count'}),
          tone: AppTone.brand,
        ),
        _Kpi(
          icon: LucideIcons.trendingUp300,
          label: 'sales.kpi_profit'.tr(),
          value: _signedMoney(profit),
          sub: 'sales.cost_n'.tr(namedArgs: {'amount': _money(sum((t) => t.cost))}),
          tone: profit < 0 ? AppTone.danger : AppTone.success,
        ),
        _Kpi(
          icon: LucideIcons.wallet300,
          label: 'sales.kpi_cash'.tr(),
          value: _money(sum((t) => t.cash)),
          sub: 'sales.kpi_cash_hint'.tr(),
          tone: AppTone.info,
        ),
        _Kpi(
          icon: LucideIcons.handCoins300,
          label: 'sales.kpi_debt'.tr(),
          value: _money(sum((t) => t.debt)),
          sub: 'sales.kpi_debt_hint'.tr(),
          tone: AppTone.warning,
        ),
      ]),
      if (failed.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        _Banner(
          icon: LucideIcons.triangleAlert300,
          text: 'sales.merged_failed'.tr(args: [failed.map((n) => '«$n»').join(tl('، '))]),
        ),
      ],
      // الجلسة المفتوحة ليست من شركات «كل الشركات» (الوطني مثلاً — من الموقع) ⇒ لا بطاقة لها: يُقال أين يُباع منها.
      if ((_openAdmin ?? '').isNotEmpty && !parts.any((p) => p.open)) ...[
        const SizedBox(height: Sp.md),
        _Banner(
          icon: LucideIcons.info300,
          text: 'sales.merged_open_outside'.trm(args: [MergedMode.currentPageName ?? ActiveCompany.current?.label ?? '—']),
        ),
      ],
      const SizedBox(height: Sp.lg),
      Text(
        'sales.merged_hint'.trm(),
        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
      ),
      const SizedBox(height: Sp.sm),
      if (_loadingOverview)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: Sp.xl),
          child: Center(child: CircularProgressIndicator()),
        )
      else
        ..._cards([
          for (final p in parts)
            _CompanySalesCard(
              key: ValueKey('sales-co-${p.company.key}'),
              part: p,
              onTap: () => MergedMode.focus.value = p.company.key,
            ),
        ]),
    ];
  }

  /// مفعّلة؟ من ردّ القائمة نفسها (المفتاح يُقرأ بالخادم).
  bool get _enabled => (_sales?.enabled ?? _items?.enabled) ?? false;

  bool get _hasData =>
      (_items?.items.isNotEmpty ?? false) || (_sales?.sales.isNotEmpty ?? false);

  /// شركة ما تعرضه الشاشة الآن لكلّ نداء — صراحةً (null = المفتوحة). الشيت يأخذها لحظة فتحه، فلا يغيّرها تبديلٌ بعده.
  String? get _co => _routedCompany?.key;

  Future<void> _loadItems() async {
    final gen = _gen;
    unawaited(_loadCats());
    unawaited(_loadPoolAcct());
    final r = await SalesApi.items(includeInactive: _showInactive, companyKey: _co);
    if (!mounted || gen != _gen) return;
    setState(() {
      _loadingItems = false;
      if (r.page != null) {
        _items = r.page;
        _itemsError = null;
      } else if (_items == null) {
        _itemsError = r.error;
      }
    });
    if (r.page == null && _items != null) {
      showSheetSnack(context, r.error ?? 'sales.load_failed'.tr(), isError: true);
    }
  }

  /// «المخزن المشترك»: بتوكن الحساب لصاحبه وحده (الموظّف لا حساب له، والموجَّه يُدار من صفحته) — مطفأٌ أو تعذّر ⇒ لا زرّ.
  Future<void> _loadPoolAcct() async {
    if (Perms.isEmployee || _co != null) return;
    try {
      final a = await AccountApi.salesPool();
      if (!mounted) return;
      setState(() => _poolAcct = a.enabled ? a : null);
    } catch (_) {
      // لا حساب بهذه الجلسة أو تعذّر الآن — اللافتة من ردّ القائمة وحدها
    }
  }

  Future<void> _openPool() async {
    final a = _poolAcct;
    if (a == null) return;
    await _after(_showSheet(context, _SalesPoolSheet(account: a, pageId: _openAdmin ?? '')));
  }

  /// «الأفرع»: تعذّرها يبقي آخر شجرةٍ مقروءة (لا تختفي الأفرع لانقطاعٍ عابر)، وخادمٌ بلا المسار ⇒ null من أوّلها.
  Future<void> _loadCats() async {
    final gen = _gen;
    final r = await SalesApi.categories(companyKey: _co);
    if (!mounted || gen != _gen || r.page == null) return;
    setState(() {
      _cats = r.page;
      if (_cat != null && !r.page!.categories.any((c) => c.id == _cat)) _cat = null;
    });
  }

  Future<void> _loadSales() async {
    final gen = _gen;
    final seq = ++_salesSeq;
    final key = _co;
    final r = await SalesApi.list(from: _day(_range.from), to: _day(_range.to), companyKey: key);
    // ردُّ فترةٍ سابقة (تغيّرت الفترة أو وصلت المحفوظة بعد أوّل جلب) لا يُعرض تحت اسم الفترة الجديدة
    if (!mounted || gen != _gen || seq != _salesSeq) return;
    setState(() {
      _loadingSales = false;
      if (r.page != null) {
        _sales = r.page;
        _salesFull = null;
        _salesError = null;
      } else if (_sales == null) {
        _salesError = r.error;
      }
    });
    if (r.page == null && _sales != null) {
      showSheetSnack(context, r.error ?? 'sales.load_failed'.tr(), isError: true);
    }
    if (r.page != null) unawaited(_loadDebts(r.page!, key));
    if (r.page != null) unawaited(_loadFullSales());
  }

  /// مبيعات الفترة كلّها للترتيب بغير «التاريخ» حين القائمة مقصوصة — للفترة والشركة نفسها (ردٌّ بعد تبديلها يُهمل).
  Future<void> _loadFullSales() async {
    final page = _sales;
    if (page == null || !page.truncated || _saleSort == saleSortDefault || _salesFull != null || _fullLoading) return;
    final gen = _gen;
    final seq = _salesSeq;
    final key = _co;
    setState(() => _fullLoading = true);
    final r = await SalesApi.list(from: _day(_range.from), to: _day(_range.to), companyKey: key, limit: 1000);
    if (!mounted) return;
    final current = gen == _gen && seq == _salesSeq;
    setState(() {
      _fullLoading = false;
      if (current && r.page != null) _salesFull = r.page;
    });
    final full = r.page;
    if (current && full != null) unawaited(_loadFullDebts(full, key));
  }

  /// حال تسديد ما لم تشمله قائمة أحدث ٣٠٠ — يُضاف لما عُرف.
  Future<void> _loadFullDebts(SalesPage full, String? key) async {
    final ids = [
      for (final s in full.sales)
        if (s.isDebt && s.isDone && (s.idx ?? '').isNotEmpty && !_debts.containsKey(s.id)) s.id,
    ];
    if (ids.isEmpty) return;
    final r = await SalesApi.debtStatus(ids, companyKey: key);
    if (!mounted || !identical(_salesFull, full)) return;
    setState(() => _debts = {..._debts, ...r.map});
  }

  void _pickSaleSort(String k) {
    setState(() => _saleSort = pickOrder('sales', _saleSort, saleSort, k));
    unawaited(_loadFullSales());
  }

  /// سطر تحت القائمة: «أحدث ٣٠٠» كما كان، أو جلب الفترة كلّها للترتيب، أو «أحدث ١٠٠٠» حين الفترة أكبر من حدّ الخادم.
  String? _salesNote(SalesPage page, SalesPage? full) {
    if (!page.truncated) return null;
    if (_saleSort == saleSortDefault) return 'sales.truncated'.tr();
    if (full == null) return _fullLoading ? tl('جارٍ جلب مبيعات الفترة كلّها للترتيب…') : 'sales.truncated'.tr();
    return full.truncated ? tl('تُعرض أحدث ١٬٠٠٠ — المجاميع أعلاه للفترة كاملة') : null;
  }

  /// «مسدّد» للبيع على الدين (المالك ٢٣ أكتوبر: «اسدد دين كيبل بيعت … يبقى معروض اجل») — رصيد المشترك الآن، طلبٌ واحد.
  Future<void> _loadDebts(SalesPage page, String? companyKey) async {
    final ids = [
      for (final s in page.sales)
        if (s.isDebt && s.isDone && (s.idx ?? '').isNotEmpty) s.id,
    ];
    final r = await SalesApi.debtStatus(ids, companyKey: companyKey);
    if (!mounted || !identical(_sales, page)) return;
    setState(() {
      _debts = r.map;
      _debtsComplete = !r.partial && !page.truncated && ids.every(r.map.containsKey);
    });
  }

  Future<void> _refresh() {
    if (_overviewMode) return _loadOverview();
    if (mounted) setState(() => _storeTick++);
    return Future.wait([_loadItems(), _loadSales(), _loadStore()]);
  }

  // ─────────────────────── «المتجر» ───────────────────────
  /// للصفحة المفتوحة، ولشركةٍ معروضة غير المفتوحة منذ ١١ ديسمبر (الدفعة د — طلباتها وقراراتها بمفتاحها، وإدارة المعروضات من
  /// صفحتها)؛ لا في «الكل». «كل الصفحات» للموظّف: صفحةٌ بلا sales.view بخريطتها لا تُسأل.
  bool get _storeAllowed {
    if (!Perms.has('sales.view') || _overviewMode) return false;
    final r = _routedCompany;
    return r == null || MergedMode.pagePerm(r.key, 'sales.view') != false;
  }

  /// التبويب ظاهر: المتجر متاحٌ للصفحة أو لها معروضٌ سابق.
  bool get _showStore => _storeAllowed && (_store?.showTab ?? false);

  /// التبويب المعروض فعلاً: «المتجر» مختارٌ وقد اختفى ⇒ «المبيعات».
  int get _shownTab => _tab == 2 && !_showStore ? 0 : _tab;

  Future<void> _loadStore() async {
    final seq = ++_storeSeq;
    final key = _co;
    // متجر شركةٍ لا يبقى معروضاً تحت اسم غيرها: تبدّلت الشركة ⇒ يُمحى حتى يصل متجرها
    if (_store != null && _storeFor != key && mounted) setState(() => _store = null);
    _storeFor = key;
    if (!_storeAllowed) {
      if (_store != null && mounted) setState(() => _store = null);
      return;
    }
    final r = await PortalStoreApi.view(companyKey: key);
    // تعذّر ⇒ يبقى ما كان (أو لا تبويب) — «المبيعات» كما كانت
    if (!mounted || seq != _storeSeq || r.view == null) return;
    setState(() {
      _store = r.view;
      if (_openStorePending && _showStore) {
        _openStorePending = false;
        _tab = 2;
      }
    });
  }

  /// «بيع» من طلب: نافذة البيع المعتادة معبّأةً بالمادّة والكمّيّة وسعر الطلب والمشترك (تُعدَّل كأيّ بيع) — فإذا سُجّل البيع صار
  /// الطلب «تمّ» برقمه ([_markStoreDone]). لا مسار مالٍ جديد: البيع والمخزون والدين من «المبيعات» نفسها.
  Future<void> _sellStoreOrder(StoreOrder o) async {
    final items = _items?.active ?? const <SaleItem>[];
    SaleItem? item;
    for (final i in items) {
      if (i.id == o.salesItemId) {
        item = i;
        break;
      }
    }
    if (item == null) {
      showSheetSnack(context, tl('«{0}» غير فعّالة بالمخزون الآن — فعّلها من «الموادّ والمخزون» أوّلاً', [o.name]), isError: true);
      return;
    }
    await _after(_showSheet(
      context,
      _NewSaleSheet(
        items: items,
        initial: _Hit(idx: o.subIdx, username: o.subUsername ?? '', name: o.subName ?? '', phone: o.subPhone),
        initialLines: [(item: item, qty: o.qty, price: o.unitPrice)],
        // بشركة التبويب صراحةً (المفتوحة null، أو الشركة المعروضة بمفتاحها) — كبقيّة بيوع القسم
        company: _routedCompany?.name,
        companyKey: _co,
        onSold: (sale) => unawaited(_markStoreDone(o, sale.id)),
        // «بيعٌ بحوالة» (٢٧ نوفمبر): طلبٌ مدفوعٌ بزين كاش/ماستر ⇒ «استلمته» معبّأ بطريقته حين يقبله الخادم
        initialPaidVia: o.isTransfer ? PaidVia.fromRequest(o.payMethod) : null,
      ),
    ));
  }

  Future<void> _markStoreDone(StoreOrder o, int saleId) async {
    final r = await PortalStoreApi.done(o.id, saleId: saleId, companyKey: _co);
    if (!mounted) return;
    showSheetSnack(
      context,
      r.ok
          ? tl('طلب المتجر «تمّ» — أُبلغ المشترك')
          : tl('سُجّل البيع، وتعذّر إغلاق طلب المتجر: {0} — اضغط «تمّ التسليم» من «المتجر»', [r.message ?? 'sales.not_saved'.tr()]),
      isError: !r.ok,
      duration: Duration(seconds: r.ok ? 3 : 8),
    );
    setState(() => _storeTick++);
    unawaited(_loadStore());
  }

  /// التبويبات. مع «المتجر» على الهاتف: بلا أيقونات و«المخزون» بدل «الموادّ والمخزون» (ثلاثةٌ بأيقوناتها لا تتّسع لعرض 320 —
  /// والنصّ لا يُقصّ)، والطلبات المفتوحة بجانب «المتجر».
  Widget _segments() {
    if (!_showStore) {
      return SheetSegmented(
        labels: ['sales.tab_sales'.tr(), 'sales.tab_items'.tr()],
        icons: const [LucideIcons.shoppingCart300, LucideIcons.boxes300],
        selectedIndex: _shownTab,
        onSelect: (i) => setState(() => _tab = i),
      );
    }
    final open = _store?.counts.open ?? 0;
    final desk = DesktopScope.of(context);
    return SheetSegmented(
      key: const ValueKey('sales-tabs-store'),
      labels: ['sales.tab_sales'.tr(), desk ? 'sales.tab_items'.tr() : tl('المخزون'), open > 0 ? tl('المتجر ({0})', [open]) : tl('المتجر')],
      icons: desk ? const [LucideIcons.shoppingCart300, LucideIcons.boxes300, LucideIcons.store300] : null,
      selectedIndex: _shownTab,
      onSelect: (i) => setState(() => _tab = i),
    );
  }

  List<Widget> _storeTab() {
    final view = _store;
    if (view == null) return const [];
    // شركةٌ معروضةٌ للعرض وحده (لم يفتح الخادم كتابة مبيعاتها، أو صفحةٌ ليست صفحة الموظّف الحاليّة): مقفلةٌ بسببها هي
    final ro = _readOnlyCompany;
    return [
      _StoreTab(
        // لكلّ شركةٍ تبويبها: لا طلبات شركةٍ تبقى تحت اسم غيرها حين يتبدّل الشريط
        key: ValueKey('store-of-${_co ?? 'open'}'),
        view: view,
        companyKey: _co,
        canItems: Perms.has('sales.items') && _enabled && ro == null,
        canSell: Perms.has('sales.sell') && _enabled && ro == null,
        lockMessage: !_enabled ? 'sales.paused'.tr() : (ro != null ? _lockText(ro) : null),
        refreshTick: _storeTick,
        onSell: (o) => unawaited(_sellStoreOrder(o)),
        onChanged: () => unawaited(_loadStore()),
      ),
    ];
  }

  /// تحت «بيع بالدين»: ما بقي منه على المشتركين الآن — حين قُرئت حالات المبيعات كلّها، وإلّا «على المشتركين» كما كان.
  String _debtSub(num sold) {
    if (sold <= 0 || !_debtsComplete) return 'sales.kpi_debt_hint'.tr();
    final left = _debts.values.fold<num>(0, (a, d) => a + d.unpaid);
    return left > 0 ? 'sales.kpi_debt_left_n'.tr(namedArgs: {'amount': _money(left)}) : 'sales.kpi_debt_paid_all'.tr();
  }

  /// «مادّة جديدة» من التصفّح: فرعها المفتوح مسبقاً (بالبحث لا فرع).
  int? get _browseCat => _search.text.trim().isEmpty ? _cat : null;

  void _showLabel(SaleItem item, {required bool canItems, String? lockMessage}) {
    unawaited(_showSheet(
      context,
      _LabelSheet(
        item: item,
        companyKey: _co,
        canItems: canItems,
        lockMessage: lockMessage,
        onCoded: () => unawaited(_loadItems()),
      ),
    ));
  }

  /// «قارئ الباركود» (١٩ ديسمبر): ما قرأه ⇒ نافذة نتيجته، وما يُختار منها ⇒ النافذة التالية (بيع، كمّيّة، تعديل، ملصق، مادّةٌ
  /// بكودها). مسحٌ آخر والنافذة مفتوحة ⇒ نتيجته هو مكانها.
  Future<void> _onScan(String code) async {
    final ro = _readOnlyCompany;
    final lock = ro == null ? null : _lockText(ro);
    final canItems = Perms.has('sales.items') && _enabled && ro == null;
    final canSell = Perms.has('sales.sell') && _enabled && ro == null;
    var c = code;
    while (true) {
      if (!mounted) return;
      final a = await showAppSheet<_ScanAction>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _ScanResultSheet(
          code: c,
          items: _items?.items ?? const <SaleItem>[],
          cats: _cats?.categories,
          canSell: canSell,
          canItems: canItems,
          lockMessage: lock,
          companyKey: _co,
        ),
      );
      if (a == null || !mounted) return;
      final it = a.item;
      switch (a.kind) {
        case 'rescan':
          c = a.code ?? c;
          continue;
        case 'assigned':
          await _refresh();
        case 'stock' when it != null:
          await _after(_showSheet(context, _StockSheet(item: it, companyKey: _co)));
        case 'edit' when it != null:
          await _after(_showSheet(context, _ItemSheet(item: it, companyKey: _co, cats: _cats)));
        case 'label' when it != null:
          _showLabel(it, canItems: canItems, lockMessage: lock);
        case 'sell' when it != null:
          await _after(_showSheet(
            context,
            _NewSaleSheet(
              items: _items?.active ?? const <SaleItem>[],
              company: _routedCompany?.name,
              companyKey: _co,
              initialLines: [(item: it, qty: 1, price: it.salePrice.round())],
            ),
          ));
        case 'new':
          await _after(_showSheet(
              context, _ItemSheet(companyKey: _co, cats: _cats, initialCode: a.code, initialCategory: _browseCat)));
      }
      return;
    }
  }

  Future<void> _after(Future<bool?> sheet) async {
    if (await sheet == true && mounted) {
      // دين المشترك والرئيسيّة يتغيّران بالبيع وإلغائه — كان يتحدّث القسم وحده فيبقى الباقي حتى سحب التحديث.
      _selfChange = true;
      SubscriberEvents.notifyChange();
      _selfChange = false;
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ReportPermissionGate(
      permission: 'sales.view',
      title: 'sales.title'.tr(),
      // «قارئ الباركود» يعمل بالصفحة كلّها (لا خانة البحث وحدها) — للشركة المعروضة بموادّها، لا في «الكل»
      child: BarcodeScanScope(
        enabled: Perms.has('sales.view') && !_overviewMode && _items != null,
        onScan: (c) => unawaited(_onScan(c)),
        child: Scaffold(
        backgroundColor: AppColors.bg,
        // على الحاسبة: رأس الصفحة بزرّها (بيع جديد / مادّة جديدة) مكان الزرّ العائم — كبقيّة صفحات الأقسام.
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(
              'sales.title'.tr(),
              style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
            ),
            iconTheme: IconThemeData(color: AppColors.textHi),
          ),
          primary: _enabled && !_overviewMode && _shownTab != 2 ? _deskPrimary() : null,
        ),
        floatingActionButton: _enabled && !_overviewMode && _shownTab != 2 && !DesktopScope.of(context) ? _fab() : null,
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _refresh,
            color: AppColors.brand,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge + Sp.huge),
              children: [
                if (_merged) ...[
                  const MergedCompanyStrip(),
                  const SizedBox(height: Sp.md),
                  if (_readOnlyCompany != null) ...[
                    _Banner(icon: LucideIcons.eye300, text: _lockText(_readOnlyCompany!)),
                    const SizedBox(height: Sp.md),
                  ] else if (_routedCompany != null) ...[
                    // الخطوة ٢: البيع والمخزون لها من هنا — اسمها ظاهرٌ فوق الأزرار فلا يُباع لشركةٍ وهو يظنّها غيرها.
                    _RoutedNote(company: _routedCompany!),
                    const SizedBox(height: Sp.md),
                  ],
                ],
                ...(_overviewMode ? _overviewContent() : _content()),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  /// الفترة من ورقة الفلاتر الموحّدة (الفترات الجاهزة والمخصّصة) — وتُحفظ.
  Future<void> _pickRange() async {
    final v = await showModalBottomSheet<RpFilterValue>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => RpFilterSheet(
        subtitle: '${'sales.title'.tr()} · ${_range.name}',
        initial: RpFilterValue(range: _range, compare: false),
        now: DateTime.now(),
        people: const [],
        showPeople: false,
        showCompare: false,
        types: const [],
      ),
    );
    if (v == null || !mounted) return;
    setState(() {
      _range = v.range;
      if (_overviewMode) {
        _loadingOverview = true;
      } else {
        _loadingSales = true;
      }
    });
    unawaited(RpPrefs.save(_prefsId, RpFilterValue(range: v.range, compare: false)));
    if (_overviewMode) {
      unawaited(_loadOverview());
    } else {
      _loadSales();
    }
  }

  /// زرّ الحاسبة: نفس فعل الزرّ العائم للتبويب المفتوح.
  Widget _deskPrimary() {
    final ro = _readOnlyCompany;
    if (ro != null) {
      return DeskPrimaryButton(
        icon: _tab == 1 ? LucideIcons.plus300 : LucideIcons.shoppingCart300,
        label: (_tab == 1 ? 'sales.new_item' : 'sales.new').tr(),
        locked: true,
        onTap: () => showNoPermission(context, action: true, message: _lockText(ro)),
      );
    }
    if (_tab == 1) {
      final can = Perms.has('sales.items');
      return DeskPrimaryButton(
        icon: LucideIcons.plus300,
        label: 'sales.new_item'.tr(),
        locked: !can,
        onTap: can
            ? () => _after(_showSheet(context, _ItemSheet(companyKey: _co, cats: _cats, initialCategory: _browseCat)))
            : () => showNoPermission(context, action: true),
      );
    }
    final can = Perms.has('sales.sell');
    final items = _items?.active ?? const <SaleItem>[];
    return DeskPrimaryButton(
      icon: LucideIcons.shoppingCart300,
      label: 'sales.new'.tr(),
      locked: !can,
      onTap: !can
          ? () => showNoPermission(context, action: true)
          : items.isEmpty
              ? () => showSheetSnack(context, 'sales.add_item_first'.tr())
              : () => _after(_showSheet(context, _NewSaleSheet(items: items, company: _routedCompany?.name, companyKey: _co))),
    );
  }

  /// على الحاسبة: البطاقات عمودين بدل عمودٍ طويل بعرض الصفحة؛ على الهاتف كما هي واحدةً تحت الأخرى.
  List<Widget> _cards(List<Widget> cards) {
    if (DesktopScope.of(context)) {
      return [DeskGrid(minTileWidth: 420, maxColumns: 2, spacing: Sp.sm, children: cards)];
    }
    return [
      for (int i = 0; i < cards.length; i++) ...[
        if (i > 0) const SizedBox(height: Sp.sm),
        cards[i],
      ],
    ];
  }

  /// أرقام المبيعات: على الحاسبة الأربعة بصفٍّ واحد، وعلى الهاتف صفّان من اثنين.
  List<Widget> _kpiRows(List<Widget> kpis) {
    // بطاقات التقارير الموحّدة: ارتفاعٌ واحد لكلّ صفّ
    Widget row(List<Widget> ks) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < ks.length; i++) ...[
                if (i > 0) const SizedBox(width: Sp.sm),
                Expanded(child: ks[i]),
              ],
            ],
          ),
        );
    if (DesktopScope.of(context)) return [row(kpis)];
    return [row(kpis.sublist(0, 2)), const SizedBox(height: Sp.sm), row(kpis.sublist(2))];
  }

  Widget _fab() {
    final ro = _readOnlyCompany;
    if (ro != null) {
      return FloatingActionButton.extended(
        heroTag: 'sales-fab-readonly',
        backgroundColor: LockedStyle.box,
        foregroundColor: LockedStyle.glyph,
        onPressed: () => showNoPermission(context, action: true, message: _lockText(ro)),
        icon: const Icon(LucideIcons.lock300, size: 16),
        label: Text((_tab == 1 ? 'sales.new_item' : 'sales.new').tr()),
      );
    }
    if (_tab == 1) {
      final can = Perms.has('sales.items');
      return FloatingActionButton.extended(
        heroTag: 'sales-fab-item',
        backgroundColor: can ? AppColors.brand : LockedStyle.box,
        foregroundColor: can ? AppColors.onBrand : LockedStyle.glyph,
        onPressed: can
            ? () => _after(_showSheet(context, _ItemSheet(companyKey: _co, cats: _cats, initialCategory: _browseCat)))
            : () => showNoPermission(context, action: true),
        icon: Icon(can ? LucideIcons.plus300 : LucideIcons.lock300, size: 16),
        label: Text('sales.new_item'.tr()),
      );
    }
    final can = Perms.has('sales.sell');
    final items = _items?.active ?? const <SaleItem>[];
    return FloatingActionButton.extended(
      heroTag: 'sales-fab-sell',
      backgroundColor: can ? AppColors.brand : LockedStyle.box,
      foregroundColor: can ? AppColors.onBrand : LockedStyle.glyph,
      onPressed: !can
          ? () => showNoPermission(context, action: true)
          : items.isEmpty
              ? () => showSheetSnack(context, 'sales.add_item_first'.tr())
              : () => _after(_showSheet(context, _NewSaleSheet(items: items, company: _routedCompany?.name, companyKey: _co))),
      icon: Icon(can ? LucideIcons.shoppingCart300 : LucideIcons.lock300, size: 16),
      label: Text('sales.new'.tr()),
    );
  }

  List<Widget> _content() {
    if (_loadingItems && _loadingSales) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: LookLoading(child: Center(child: CircularProgressIndicator())),
        ),
      ];
    }
    if (_items == null && _sales == null) {
      return [
        _Notice(
          icon: LucideIcons.shoppingCart300,
          text: _salesError ?? _itemsError ?? 'sales.load_failed'.tr(),
          action: TextButton.icon(
            onPressed: _refresh,
            icon: const Icon(LucideIcons.refreshCw300, size: 16),
            label: Text('common.retry'.tr()),
          ),
        ),
      ];
    }
    if (!_enabled && !_hasData) {
      return [
        _Notice(
          icon: LucideIcons.shoppingCart300,
          text: (_readOnlyCompany != null ? 'sales.merged_off' : 'sales.off').tr(),
        ),
      ];
    }
    return [
      if (!_enabled) ...[
        _Banner(icon: LucideIcons.info300, text: 'sales.paused'.tr()),
        const SizedBox(height: Sp.md),
      ],
      _segments(),
      const SizedBox(height: Sp.md),
      ...switch (_shownTab) {
        1 => _itemsTab(),
        2 => _storeTab(),
        _ => _salesTab(),
      },
    ];
  }

  // ─────────────────────────── المبيعات ───────────────────────────
  List<Widget> _salesTab() {
    final page = _sales;
    final full = page != null && page.truncated && _saleSort != saleSortDefault ? _salesFull : null;
    final note = page == null ? null : _salesNote(page, full);
    final t = page?.totals ?? const SalesTotals();
    final ro = _readOnlyCompany;
    final canVoid = Perms.has('sales.void') && _enabled && ro == null;
    final canResolve = Perms.has('sales.sell') && _enabled && ro == null;
    return [
      RpHeader(period: RpPeriod(name: _range.name, range: _range.rangeText), onPeriod: _pickRange),
      const SizedBox(height: Sp.md),
      if (page == null)
        _Notice(icon: LucideIcons.shoppingCart300, text: _salesError ?? 'sales.load_failed'.tr())
      else ...[
        ..._kpiRows([
          _Kpi(
            icon: LucideIcons.shoppingCart300,
            label: 'sales.kpi_revenue'.tr(),
            value: _money(t.revenue),
            sub: 'sales.count_n'.tr(namedArgs: {'n': '${t.count}'}),
            tone: AppTone.brand,
          ),
          _Kpi(
            icon: LucideIcons.trendingUp300,
            label: 'sales.kpi_profit'.tr(),
            value: _signedMoney(t.profit),
            sub: 'sales.cost_n'.tr(namedArgs: {'amount': _money(t.cost)}),
            tone: t.profit < 0 ? AppTone.danger : AppTone.success,
          ),
          _Kpi(
            icon: LucideIcons.wallet300,
            label: 'sales.kpi_cash'.tr(),
            value: _money(t.cash),
            sub: t.transfers > 0 ? 'sales.kpi_cash_tw'.tr(namedArgs: {'amount': _money(t.transfers)}) : 'sales.kpi_cash_hint'.tr(),
            tone: AppTone.info,
          ),
          // «بيع بالدين» = ما بيع على الدين بالفترة (لا يتغيّر بالتسديد)، وتحته ما بقي منه على المشتركين الآن — كان
          // «على الدين 40,000» يبقى بعد التسديد فيُربك (المالك ٢٣ أكتوبر: «٤٠ مافهمت هاي»).
          _Kpi(
            icon: LucideIcons.handCoins300,
            label: 'sales.kpi_debt'.tr(),
            value: _money(t.debt),
            sub: _debtSub(t.debt),
            tone: AppTone.warning,
          ),
        ]),
        if (page.unresolved > 0) ...[
          const SizedBox(height: Sp.md),
          _Banner(
            icon: LucideIcons.triangleAlert300,
            text: page.unresolved == 1
                ? 'sales.unresolved'.tr()
                : 'sales.unresolved_n'.tr(namedArgs: {'n': '${page.unresolved}'}),
          ),
        ],
        const SizedBox(height: Sp.md),
        if (_loadingSales)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Sp.xl),
            child: LookLoading(child: Center(child: CircularProgressIndicator())),
          )
        else
          _salesList((full ?? page).sales, canVoid: canVoid, canResolve: canResolve, lockMessage: ro == null ? null : _lockText(ro)),
        if (note != null) ...[
          const SizedBox(height: Sp.md),
          Text(
            note,
            key: const ValueKey('sales-note'),
            textAlign: TextAlign.center,
            style: AppType.muted().copyWith(fontSize: 11.5),
          ),
        ],
      ],
    ];
  }

  static bool _saleMatches(Sale s, String q) {
    final n = q.toLowerCase().replaceFirst('#', '');
    if ('${s.id}' == n) return true;
    bool has(String? v) => (v ?? '').toLowerCase().contains(n);
    return has(s.customerName) || has(s.username) || has(s.customerLabel) || s.lines.any((l) => has(l.name));
  }

  /// البيوع ببطاقة التقارير الموحّدة (المالك ٢٣ نوفمبر: «ذني القسمين هم يحتاج ترتب التصميم مالتهم»): العنوان وعددها، البحث، ثمّ
  /// تحت كلّ يومٍ بيوعه سطوراً — بدل بطاقةٍ كبيرة لكلّ بيع.
  Widget _salesList(List<Sale> sales, {required bool canVoid, required bool canResolve, String? lockMessage}) {
    final q = _saleQ.trim();
    final matched = q.isEmpty ? sales : [for (final s in sales) if (_saleMatches(s, q)) s];
    // «رتّب حسب» (المرحلة ٤): «التاريخ» مجمّعٌ يوماً بيوم كما كان (والأقدم عكسه حرفاً)، وغيره قائمةٌ واحدة والتاريخ على كلّ سطر
    final shown = sortList<Sale>(matched, _saleSort, saleSort,
        (s, k) => saleSortValue(k, status: s.status, total: s.total, profit: s.profit, customerName: s.customerName, username: s.username));
    final byDay = _saleSort.key == 'date';
    final groups = <({String day, List<Sale> rows})>[];
    for (final s in shown) {
      final at = s.createdAt;
      final day = !byDay || at == null ? '' : iqDateOf(at);
      if (groups.isEmpty || groups.last.day != day) {
        groups.add((day: day, rows: [s]));
      } else {
        groups.last.rows.add(s);
      }
    }
    return RpCard(
      key: const ValueKey('sales-list'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, Sp.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(
            icon: LucideIcons.listOrdered300,
            title: tl('البيوع'),
            tone: RpTone.neutral,
            trailing: Text(tl('{0} بيع', [formatIQD(sales.length)]), style: AppType.pillBold(color: AppColors.textMid)),
          ),
          if (sales.isEmpty) ...[
            const SizedBox(height: Sp.lg),
            Center(
              child: Text('sales.empty'.tr(), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
            ),
            const SizedBox(height: Sp.sm),
          ] else ...[
            const SizedBox(height: Sp.md),
            RpSearchBox(
              key: const ValueKey('sales-search'),
              query: _saleQ,
              hint: tl('ابحث بالزبون أو المادّة أو رقم البيع'),
              onChanged: (v) => setState(() => _saleQ = v),
            ),
            if (sales.length > 1) ...[
              const SizedBox(height: Sp.sm),
              RpSortChips(key: const ValueKey('sales-sort'), fields: saleSort, value: _saleSort, onPick: _pickSaleSort),
            ],
            if (shown.isEmpty) ...[
              const SizedBox(height: Sp.lg),
              Center(child: Text(tl('لا بيع يطابق «{0}»', [q]), style: AppType.muted(color: AppColors.textMid))),
              const SizedBox(height: Sp.sm),
            ],
            for (final g in groups) ...[
              const SizedBox(height: Sp.md),
              if (g.day.isNotEmpty) RpDayHead(day: RpDay(date: g.day, count: g.rows.length, sum: null, rows: const []), unit: tl('بيع')),
              for (final (i, sale) in g.rows.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
                _SaleTile(
                  sale: sale,
                  showDate: !byDay,
                  debt: _debts[sale.id],
                  canVoid: canVoid,
                  canResolve: canResolve,
                  lockMessage: lockMessage,
                  printCompany: _routedCompany?.key,
                  onVoid: () => _after(_showSheet(context, _VoidSheet(sale: sale, companyKey: _co))),
                  onResolve: () => _after(_showSheet(context, _ResolveSheet(sale: sale, companyKey: _co))),
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }

  // ─────────────────────────── الموادّ ───────────────────────────
  List<Widget> _itemsTab() {
    final page = _items;
    if (page == null) {
      return [_Notice(icon: LucideIcons.boxes300, text: _itemsError ?? 'sales.load_failed'.tr())];
    }
    final ro = _readOnlyCompany;
    final canItems = Perms.has('sales.items') && _enabled && ro == null;
    final lock = ro == null ? null : _lockText(ro);
    final s = _search.text.trim().toLowerCase();
    // «الأفرع» (١٩ ديسمبر): بلا بحث ⇒ تصفّحٌ بالفرع المفتوح (موادّه المباشرة، وفي «كلّ الموادّ» ما بلا فرع)؛ بالبحث ⇒ الموادّ كلّها
    // ومسار فرع كلٍّ تحت اسمها. خادمٌ بلا أفرع ⇒ القائمة كما كانت حرفاً.
    final cats = _cats?.categories;
    final browsing = cats != null && s.isEmpty;
    final known = <int>{...?cats?.map((c) => c.id)};
    final cur = browsing && _cat != null && known.contains(_cat) ? _cat : null;
    int? catOf(SaleItem i) => i.categoryId != null && known.contains(i.categoryId) ? i.categoryId : null;
    final curName = cur == null ? null : SaleCategoryTree.pathOf(cats!, cur).last.name;
    final matched = s.isEmpty
        ? (browsing ? page.items.where((i) => catOf(i) == cur).toList() : page.items)
        : page.items
            .where((i) => i.name.toLowerCase().contains(s) || (i.code ?? '').toLowerCase().contains(s))
            .toList();
    // «رتّب حسب» (المرحلة ٤): الأنفع ثمّ يقلب ثمّ ترتيب الخادم (الفعّالة أوّلاً بالاسم)
    final shown = sortOrKeep<SaleItem>(matched, _itemSort, itemSort,
        (i, k) => itemSortValue(k, name: i.name, qty: i.qty, salePrice: i.salePrice, stockValue: i.stockValue));
    final poolShown = page.pool != null || (_poolAcct != null && canItems);
    return [
      if (poolShown) ...[
        _PoolBanner(pool: page.pool, account: _poolAcct, onManage: _poolAcct != null && canItems ? _openPool : null),
        const SizedBox(height: Sp.sm),
      ],
      Row(
        children: [
          Expanded(
            child: _Kpi(
              icon: LucideIcons.boxes300,
              label: 'sales.kpi_stock_value'.tr(),
              value: _money(page.stockValue),
              sub: 'sales.kpi_stock_value_hint'.tr(),
              tone: AppTone.brand,
            ),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: _Kpi(
              icon: LucideIcons.triangleAlert300,
              label: 'sales.kpi_out'.tr(),
              value: '${page.outOfStock}',
              sub: 'sales.kpi_items_n'.tr(namedArgs: {'n': '${page.count}'}),
              tone: page.outOfStock > 0 ? AppTone.danger : AppTone.success,
            ),
          ),
        ],
      ),
      // خانة العطلان (لا تُباع ولا خسارة حتى تُحسم) — تنبيهٌ حين توجد وحدها.
      if (page.defectiveItems > 0) ...[
        const SizedBox(height: Sp.sm),
        _Banner(
          icon: LucideIcons.wrench300,
          text: 'sales.defective_banner_n'.tr(namedArgs: {'n': '${page.defectiveItems}', 'amount': _money(page.defectiveValue)}),
        ),
      ],
      const SizedBox(height: Sp.md),
      if (page.items.isNotEmpty) ...[
        SheetSearchField(
          controller: _search,
          hint: 'sales.search_items'.tr(),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Sp.sm),
      ],
      Row(
        children: [
          Switch(
            value: _showInactive,
            activeThumbColor: AppColors.brand,
            onChanged: (v) {
              setState(() => _showInactive = v);
              _loadItems();
            },
          ),
          const SizedBox(width: Sp.xs),
          Expanded(
            child: Text(
              'sales.show_inactive'.tr(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
            ),
          ),
        ],
      ),
      Row(
        key: const ValueKey('sales-scan-hint'),
        children: [
          Icon(LucideIcons.scanBarcode300, size: 14, color: AppColors.textLow),
          const SizedBox(width: Sp.xs),
          Expanded(
            child: Text(
              tl('قارئ الباركود يعمل هنا — امسح أيّ كود'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
            ),
          ),
          // الهاتف: الكاميرا قارئٌ أيضاً (المرحلة ٢) — الكود نفسه لمسار القارئ
          CameraScanButton(key: const ValueKey('sales-camera-scan'), onCode: (c) => unawaited(_onScan(c))),
        ],
      ),
      const SizedBox(height: Sp.sm),
      if (browsing) ...[
        _CategoryNav(
          cats: cats,
          current: cur,
          onOpen: (id) => setState(() => _cat = id),
          locked: !canItems,
          lockMessage: lock,
          onAdd: () => _after(_showSheet(context, _CategorySheet(page: _cats!, defaultParent: cur, companyKey: _co))),
          onEdit: (c) => _after(_showSheet(context, _CategorySheet(page: _cats!, target: c, companyKey: _co))),
        ),
        const SizedBox(height: Sp.md),
      ],
      if (page.items.isEmpty)
        _Notice(icon: LucideIcons.boxes300, text: 'sales.items_empty'.tr())
      else if (shown.isEmpty)
        browsing
            ? _BranchNote(cur == null ? tl('كلّ الموادّ في أفرعها') : tl('لا موادّ مباشرةً هنا — افتح فرعاً أو أضف مادّة'))
            : _Notice(icon: LucideIcons.search300, text: 'sales.no_results'.tr())
      else ...[
        if (browsing && (cur != null || cats.isNotEmpty)) ...[
          Text(
            curName == null
                ? tl('{0} ({1})', [SaleCategoryTree.noCategory, shown.length])
                : tl('موادّ «{0}» نفسها ({1})', [curName, shown.length]),
            key: const ValueKey('sales-cat-items-head'),
            style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: Sp.sm),
        ],
        if (shown.length > 1) ...[
          RpSortChips(
            key: const ValueKey('items-sort'),
            fields: itemSort,
            value: _itemSort,
            onPick: (k) => setState(() => _itemSort = pickTri('sales-items', _itemSort, itemSort, k)),
          ),
          const SizedBox(height: Sp.sm),
        ],
        ..._cards([
          for (final item in shown)
            _ItemTile(
              item: item,
              locked: !canItems,
              lockMessage: lock,
              path: !browsing && cats != null && cats.isNotEmpty ? SaleCategoryTree.label(cats, item.categoryId) : null,
              onLabel: () => _showLabel(item, canItems: canItems, lockMessage: lock),
              onStock: () => _after(_showSheet(context, _StockSheet(item: item, companyKey: _co))),
              onDefect: () => _after(_showSheet(context, _DefectSheet(item: item, companyKey: _co))),
              onEdit: () => _after(_showSheet(context, _ItemSheet(item: item, companyKey: _co, cats: _cats))),
              onMoves: () =>
                  _showSheet(context, _MovesSheet(item: item, canItems: canItems, onChanged: _refresh, companyKey: _co)),
            ),
        ]),
      ],
    ];
  }
}

// ═══════════════════════════ مساعدات ═══════════════════════════

String _money(num v) => '$kCurrencyCode ${formatIQD(v)}';

/// «دين 15,000» · «رصيد له 20,000» · «صفر» — رصيد المشترك سالبٌ للدين.
String _balanceText(num b) {
  if (b < 0) return 'sales.bal_debt'.tr(namedArgs: {'amount': _money(-b)});
  if (b > 0) return 'sales.bal_credit'.tr(namedArgs: {'amount': _money(b)});
  return 'sales.bal_zero'.tr();
}

/// ما جرى بإلغاء بيعٍ على الدين: النقد المُرجَع أو بقاؤه رصيداً، وإنقاص الدين.
String _voidDoneText(Sale s) => [
      if (s.voidMode == 'cash') 'sales.void_done_cash'.tr(namedArgs: {'amount': _money(s.voidRefund ?? 0)}),
      if (s.voidMode == 'credit') 'sales.void_done_credit'.tr(),
      (s.voidDebt ?? 0) > 0
          ? 'sales.void_done_debt'.tr(namedArgs: {'amount': _money(s.voidDebt ?? 0)})
          : 'sales.void_done_nodebt'.tr(),
    ].join(' · ');

// «IQD -1,500» — الرمز ثمّ الرقم بإشارته: تسلسلٌ لاتينيّ واحد يُرسم كما كُتب (كان «-IQD 1,500» ⇒ الناقص يمين المبلغ)
String _signedMoney(num v) => '$kCurrencyCode ${v < 0 ? '-' : ''}${formatIQD(v)}';

String _day(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// «راوتر ×2، كيبل ×10» — كلّ اسمٍ معزولٌ باتّجاهه، والكمّيّة وحدها (أسماءٌ
/// لاتينيّة مثل «ONU هواوي» لا تقلب السطر).
String _linesText(List<SaleLine> lines) => lines.isEmpty
    ? '—'
    : lines.map((l) => '${iso(l.name)} ${iso('×${_qty(l.qty)}')}').join(tl('، '));

String _qty(num q) {
  if (q == q.roundToDouble()) return q.round().toString();
  var s = q.toStringAsFixed(3);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

/// «23 تشرين الأوّل · 18:05» لا «2026/10/23 18:05» (المالك ٢٤ أكتوبر).
String _time(DateTime? at) => at == null ? '' : '${iqDateOf(at)} · ${DateFormat('HH:mm').format(at)}';

/// «شراء» بسجلّ حركات المشترك (١٨ نوفمبر — المقترح: «الإلغاء موجود بقسم المبيعات، وأضيف زرّه بسجلّ المشترك»): يفتح «إلغاء البيع»
/// القائم ([_VoidSheet] — بقواعده وصلاحيّته) لبيعٍ برقمه [saleId] من قائمة يومه [day] (YYYY-MM-DD بتوقيت بغداد؛ لا قراءة بيعٍ منفرد).
/// ⇒ true حين تغيّر شيء؛ null حين لم يُفتح (لم يوجد بيومه — أُلغي أو تعذّرت القراءة: رسالةٌ تقول ذلك).
Future<bool?> openSaleVoidById(BuildContext context, {required int saleId, required String day}) async {
  final r = await SalesApi.list(from: day, to: day, companyKey: null);
  if (!context.mounted) return null;
  Sale? sale;
  for (final s in r.page?.sales ?? const <Sale>[]) {
    if (s.id == saleId) {
      sale = s;
      break;
    }
  }
  if (sale == null) {
    showSheetSnack(context, r.error ?? tl('تعذّر العثور على البيع #{0} — افتحه من قسم المبيعات', [saleId]), isError: true);
    return null;
  }
  return _showSheet(context, _VoidSheet(sale: sale, companyKey: null));
}

Future<bool?> _showSheet(BuildContext context, Widget sheet) {
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => sheet,
  );
}

class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.icon,
    required this.label,
    required this.value,
    required this.tone,
    this.sub,
  });
  final IconData icon;
  final String label;
  final String value;
  final String? sub;
  final AppTone tone;

  static RpTone _rp(AppTone t) => switch (t) {
        AppTone.success => RpTone.money,
        AppTone.warning => RpTone.debt,
        AppTone.danger => RpTone.loss,
        AppTone.brand => RpTone.brand,
        AppTone.info => RpTone.info,
        _ => RpTone.neutral,
      };

  /// بطاقة رقمٍ بشكل التقارير الموحّدة (RpKpiCard): مربّع أيقونةٍ بلون عائلته، والرقم يصغر ولا يُقصّ، وسطره تحته كاملاً.
  @override
  Widget build(BuildContext context) => RpKpiCard(
        kpi: RpKpi(label: label, value: 0, display: value, icon: icon, tone: _rp(tone), hint: sub),
        compareWith: '',
      );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(icon, size: 34, color: AppColors.textLow),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppType.label(color: AppColors.textMid).copyWith(height: 1.6),
          ),
          if (action != null) ...[
            const SizedBox(height: Sp.sm),
            action!,
          ],
        ],
      ),
    );
  }
}

/// تنبيهٌ بلون التحذير — «لم يُحسم» و«موقوفة».
class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.warningSoftBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppTone.warning.fill.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 15, color: AppTone.warning.onSoft),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: AppType.muted(color: AppTone.warning.onSoft).copyWith(fontSize: 12.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// «كل الشركات» — الخطوة ٢: سطرٌ هادئ أعلى قسم شركةٍ موجَّهة مفتوحةٍ كتابتُها — «البيع والمخزون هنا لشركة «X»» بلونها.
class _RoutedNote extends StatelessWidget {
  const _RoutedNote({required this.company});
  final MergedCompany company;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: AppColors.company(company.colorIndex), shape: BoxShape.circle),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              'sales.merged_routed'.trm(args: [company.name]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.body(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// «كل الشركات» — شركةٌ واحدة في «الكل»: مبيعاتها وموادّها بالفترة، أو سبب تعذّرها (لا يُجمع صفراً).
class _CoSales {
  const _CoSales({required this.company, required this.open, this.sales, this.items, this.error});
  final MergedCompany company;

  /// شركة الجلسة المفتوحة (يُباع منها).
  final bool open;
  final SalesPage? sales;
  final SaleItemsPage? items;
  final String? error;
}

/// بطاقة شركةٍ في «الكل»: لونها واسمها، أرقام فترتها الأربعة، وعدد مبيعاتها ومخزونها — الضغط يعرضها وحدها.
class _CompanySalesCard extends StatelessWidget {
  const _CompanySalesCard({super.key, required this.part, required this.onTap});
  final _CoSales part;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final c = part.company;
    final s = part.sales;
    final it = part.items;
    Widget stat(String label, String value, Color color) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro()),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  value,
                  style: AppType.label(color: color).copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        );
    final List<Widget> body;
    if (s == null) {
      body = [
        Text(
          part.error ?? 'sales.load_failed'.tr(),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: AppType.muted(color: AppTone.danger.fill).copyWith(fontSize: 12.5),
        ),
      ];
    } else if (!s.enabled && s.totals.count == 0 && (it?.items.isEmpty ?? true)) {
      body = [
        Text('sales.merged_off'.tr(), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
      ];
    } else {
      final t = s.totals;
      body = [
        Row(
          children: [
            stat('sales.kpi_revenue'.tr(), formatIQD(t.revenue), AppTone.brand.fill),
            const SizedBox(width: Sp.sm),
            stat('sales.kpi_profit'.tr(), '${t.profit < 0 ? '-' : ''}${formatIQD(t.profit)}',
                t.profit < 0 ? AppTone.danger.fill : AppTone.success.fill),
            const SizedBox(width: Sp.sm),
            stat('sales.kpi_cash'.tr(), formatIQD(t.cash), AppTone.info.fill),
            const SizedBox(width: Sp.sm),
            stat('sales.kpi_debt'.tr(), formatIQD(t.debt), AppTone.warning.fill),
          ],
        ),
        const SizedBox(height: Sp.sm),
        Text(
          [
            'sales.count_n'.tr(namedArgs: {'n': '${t.count}'}),
            if (it != null) 'sales.merged_stock'.tr(namedArgs: {'amount': _money(it.stockValue), 'n': '${it.outOfStock}'}),
            if (s.unresolved > 0) 'sales.merged_unresolved'.tr(namedArgs: {'n': '${s.unresolved}'}),
            if (!s.enabled) 'sales.merged_paused'.tr(),
          ].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
        ),
      ];
    }
    return Look.shadowed(radius: R.lg, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      child: InkWell(
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.lg)),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: AppColors.company(c.colorIndex), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: Sp.sm),
                  // الاسم وشارة «المفتوحة» معاً، والسهم بالطرف — لا يقتسم السهمُ الفراغ مع الاسم فيقع وسط البطاقة.
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.bodyStrong(color: AppColors.textHi),
                          ),
                        ),
                        if (part.open) ...[
                          const SizedBox(width: Sp.x6),
                          _Chip('sales.merged_open'.trm(), AppTone.brand),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
                ],
              ),
              const SizedBox(height: Sp.sm),
              ...body,
            ],
          ),
        ),
      ),
    ));
  }
}

/// شارة حالة صغيرة.
class _Chip extends StatelessWidget {
  const _Chip(this.text, this.tone);
  final String text;
  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 2),
      decoration: BoxDecoration(
        color: tone.softBg,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Text(text, style: AppType.micro(color: tone.onSoft).copyWith(fontWeight: FontWeight.w700)),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.tone,
    required this.locked,
    required this.onTap,
    this.lockMessage,
    this.dense = false,
  });
  final String label;
  final IconData icon;
  final AppTone tone;
  final bool locked;
  final VoidCallback onTap;

  /// أصغر (سطر البيع الموحّد) — ٣٢ بدل ٣٦.
  final bool dense;

  /// سبب القفل إن لم يكن الصلاحيّة («كل الشركات»: شركةٌ للعرض).
  final String? lockMessage;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = locked ? LockedStyle.glyph : tone.fill;
    final button = Material(
      color: locked ? LockedStyle.box : tone.softBg,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: locked ? () => showNoPermission(context, action: true, message: lockMessage) : onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: dense ? Sp.sm + 2 : Sp.md),
          child: SizedBox(
            height: dense ? 32 : 36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(locked ? LucideIcons.lock300 : icon, size: dense ? 14 : 15, color: fg),
                const SizedBox(width: Sp.x6),
                Text(
                  label,
                  style: AppType.label(color: fg).copyWith(fontSize: dense ? 12.5 : 13, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!locked) return button;
    return Semantics(
      button: true,
      label: 'locked.a11y'.tr(args: [label]),
      excludeSemantics: true,
      child: button,
    );
  }
}

({String label, AppTone tone}) _saleState(Sale s, [SaleDebtStatus? debt]) {
  switch (s.status) {
    case 'done':
      if (s.isDebt && debt != null && debt.isPaid) return (label: 'sales.st_paid'.tr(), tone: AppTone.success);
      if (s.isDebt && debt != null && debt.isPartial) return (label: 'sales.st_partial'.tr(), tone: AppTone.warning);
      return s.isDebt
          ? (label: 'sales.st_debt'.tr(), tone: AppTone.info)
          : (label: s.viaLabel ?? 'sales.st_cash'.tr(), tone: AppTone.success);
    case 'void':
      return (label: 'sales.st_void'.tr(), tone: AppTone.brand);
    case 'failed':
      return (label: 'sales.st_failed'.tr(), tone: AppTone.danger);
    case 'unknown':
      return (label: 'sales.st_unknown'.tr(), tone: AppTone.warning);
    case 'void_unknown':
      return (label: 'sales.st_void_unknown'.tr(), tone: AppTone.warning);
    case 'voiding':
      return s.resolvable()
          ? (label: 'sales.st_void_unknown'.tr(), tone: AppTone.warning)
          : (label: 'sales.st_voiding'.tr(), tone: AppTone.warning);
    default:
      return s.resolvable()
          ? (label: 'sales.st_unknown'.tr(), tone: AppTone.warning)
          : (label: 'sales.st_pending'.tr(), tone: AppTone.warning);
  }
}

class _SaleTile extends StatelessWidget {
  const _SaleTile({
    required this.sale,
    required this.canVoid,
    required this.canResolve,
    required this.onVoid,
    required this.onResolve,
    this.debt,
    this.lockMessage,
    this.printCompany,
    this.showDate = false,
  });

  /// مرتّبةٌ بغير التاريخ (قائمةٌ واحدة بلا رؤوس أيّام) ⇒ «2026/11/22» على السطر فوق ساعته — كحركات التقارير.
  final bool showDate;

  /// سبب قفل الإلغاء والحسم إن لم يكن الصلاحيّة.
  final String? lockMessage;

  /// «كل الشركات»: شركة البيع لوصله (تصميمها واسمها) — null الجلسة المفتوحة.
  final String? printCompany;
  final Sale sale;

  /// حالة تسديده إن كان على الدين ومكتملاً.
  final SaleDebtStatus? debt;
  final bool canVoid;
  final bool canResolve;
  final VoidCallback onVoid;
  final VoidCallback onResolve;

  /// مربّع السطر بحال البيع: نقدٌ أخضر، دينٌ كهرمانيّ، مُلغى رماديّ، ما لم يُحسم تحذير.
  static IconData _icon(Sale s, SaleDebtStatus? debt) {
    if (s.isVoid) return LucideIcons.undo2300;
    if (s.isFailed) return LucideIcons.x300;
    if (!s.isDone) return LucideIcons.triangleAlert300;
    if (s.isDebt) return debt != null && debt.isPaid ? LucideIcons.circleCheck300 : LucideIcons.handCoins300;
    return LucideIcons.wallet300;
  }

  static RpTone _tone(Sale s, AppTone t) {
    if (s.isVoid) return RpTone.neutral;
    return switch (t) {
      AppTone.success => RpTone.money,
      AppTone.danger => RpTone.loss,
      AppTone.info => RpTone.info,
      AppTone.brand => RpTone.brand,
      _ => RpTone.debt,
    };
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final debtNow = sale.isDone && sale.isDebt ? debt : null;
    final st = _saleState(sale, debtNow);
    final dim = sale.isVoid || sale.isFailed;
    final who = sale.employeeId == null ? 'sales.manager'.tr() : (sale.by ?? 'settle.employee'.tr());
    final strike = dim ? TextDecoration.lineThrough : null;
    final at = sale.createdAt;
    final tone = _tone(sale, st.tone);
    final printable = sale.isDone || sale.isVoid;
    // سطرٌ بشكل التقارير الموحّدة (٢٣ نوفمبر): مربّع الحال، الزبون ورقمه، الموادّ، المنفّذ — والمبلغ وساعته بطرفه، واليوم في رأس
    // مجموعته؛ ثمّ سطر الحال والربح والأفعال (الوصل، الإلغاء، الحسم) تحت النصّ.
    return Padding(
      key: ValueKey('sale-row-${sale.id}'),
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RpIconBox(icon: _icon(sale, debtNow), tone: tone, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(
                          text: iso(sale.customerLabel),
                          style: AppType.bodyBold(color: dim ? AppColors.textMid : AppColors.textHi),
                        ),
                        TextSpan(text: '  #${sale.id}', style: AppType.micro(color: AppColors.textLow)),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      _linesText(sale.lines),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.micro(color: dim ? AppColors.textLow : AppColors.textBody).copyWith(decoration: strike),
                    ),
                    Text(
                      [
                        who,
                        if (sale.customerKind == 'subscriber' && sale.username != null && sale.customerName != null)
                          iso(sale.username!),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                    if (debtNow != null && !debtNow.isPaid)
                      Text(
                        debtNow.isPartial
                            ? 'sales.debt_partial_n'.tr(namedArgs: {'paid': _money(debtNow.paid), 'left': _money(debtNow.unpaid)})
                            : 'sales.debt_now_n'.tr(namedArgs: {'amount': _money(debtNow.balance.abs())}),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.micro(color: debtNow.isPartial ? AppColors.warningFill : AppColors.textMid),
                      ),
                    if (sale.isVoid && sale.voidReason != null)
                      Text(
                        'sales.void_reason_n'.tr(namedArgs: {'reason': sale.voidReason!}),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.micro(color: AppColors.textMid),
                      ),
                    if (sale.isVoid && sale.isDebt && sale.voidMode != null)
                      Text(
                        _voidDoneText(sale),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.micro(color: AppColors.textMid),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      formatIQD(sale.total),
                      maxLines: 1,
                      style: AppType.bodyStrong(color: dim ? AppColors.textLow : AppColors.textHi).copyWith(decoration: strike),
                    ),
                  ),
                  if (at != null && showDate)
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(DateFormat('yyyy/MM/dd').format(at),
                          key: ValueKey('sale-date-${sale.id}'), maxLines: 1, style: AppType.microBold(color: AppColors.textMid)),
                    ),
                  if (at != null) Text(clock12Ar(at), maxLines: 1, style: AppType.micro(color: AppColors.textLow)),
                ],
              ),
            ],
          ),
          const SizedBox(height: Sp.x6),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 36 + Sp.md),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: Sp.sm,
                    runSpacing: Sp.xxs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _Chip(st.label, st.tone),
                      if (!dim)
                        Text(
                          'sales.profit_n'.tr(namedArgs: {'amount': _signedMoney(sale.profit)}),
                          style: AppType.microBold(color: sale.profit < 0 ? AppColors.error : AppColors.success),
                        ),
                    ],
                  ),
                ),
                // وصل البيع (PDF بورق الطباعة نفسه) — للمكتمل والمُلغى (بختمه).
                if (printable)
                  Tooltip(
                    message: 'sales.print_receipt'.tr(),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(R.md),
                      onTap: () async {
                        final r = await SalePrint.printReceipt(sale, companyKey: printCompany);
                        if (context.mounted) showPrintResult(context, r);
                      },
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(LucideIcons.printer300, size: 16, color: AppColors.textBody),
                      ),
                    ),
                  ),
                if (sale.voidable) ...[
                  const SizedBox(width: Sp.xs),
                  _ActionButton(
                    label: 'sales.void'.tr(),
                    icon: LucideIcons.undo2300,
                    tone: AppTone.danger,
                    locked: !canVoid,
                    lockMessage: lockMessage,
                    onTap: onVoid,
                    dense: true,
                  ),
                ],
                if (sale.resolvable()) ...[
                  const SizedBox(width: Sp.xs),
                  _ActionButton(
                    label: 'sales.resolve'.tr(),
                    icon: LucideIcons.triangleAlert300,
                    tone: AppTone.warning,
                    // حسم إلغاءٍ «غير مؤكَّد» بصلاحيّة الإلغاء، وحسم بيعٍ بصلاحيّة البيع.
                    locked: sale.resolvesVoid ? !canVoid : !canResolve,
                    lockMessage: lockMessage,
                    onTap: onResolve,
                    dense: true,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({
    required this.item,
    required this.locked,
    required this.onStock,
    required this.onDefect,
    required this.onEdit,
    required this.onMoves,
    required this.onLabel,
    this.lockMessage,
    this.path,
  });
  final SaleItem item;
  final bool locked;

  /// «ملصق» بالباركود (١٩ ديسمبر) — للعرض أيضاً (الطباعة لا تكتب؛ «ولّد كوداً» وحده مقفل).
  final VoidCallback onLabel;

  /// مسار فرعها — بالبحث وحده (التصفّح بالأفرع يعرفه).
  final String? path;

  /// سبب القفل إن لم يكن الصلاحيّة.
  final String? lockMessage;
  final VoidCallback onStock;

  /// حسم العطلان (تصلّحت / ما تتصلّح / رجّعتها للمورّد) — شارةٌ حين يوجد.
  final VoidCallback onDefect;
  final VoidCallback onEdit;
  final VoidCallback onMoves;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // بطاقةٌ كالويب (المالك ٢٤ أكتوبر: «المخزون … الاعتناء بالتصميم»): الاسم ورمزه، ثمّ الكمّيّة بارزةً
    // (أو «نافدة») وقيمتها، ثمّ ثلاث خانات البيع/الكلفة/ربح الوحدة، ثمّ ثلاثة أزرار بأسمائها لا أيقوناتٌ وحدها.
    return Opacity(
      opacity: item.active ? 1 : 0.6,
      child: Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: item.outOfStock && item.active ? AppColors.dangerSoftBorder : AppColors.border),
        )),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    iso(item.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
                if (item.code != null) ...[
                  const SizedBox(width: Sp.x6),
                  _Chip(item.code!, AppTone.brand),
                ],
                if (!item.active) ...[
                  const SizedBox(width: Sp.x6),
                  _Chip('sales.inactive'.tr(), AppTone.warning),
                ],
              ],
            ),
            if (path != null) ...[
              const SizedBox(height: 2),
              Text(
                iso(path!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
              ),
            ],
            if (item.hasDefective) ...[
              const SizedBox(height: Sp.x6),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _DefectiveChip(item: item, locked: locked, lockMessage: lockMessage, onTap: onDefect),
              ),
            ],
            const SizedBox(height: Sp.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  item.outOfStock ? 'sales.kpi_out'.tr() : saleQtyText(item.qty, item.unit),
                  style: AppType.label(color: item.outOfStock ? AppColors.error : AppColors.textHi)
                      .copyWith(fontSize: 19, fontWeight: FontWeight.w700, height: 1.1),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(
                    'sales.stock_value_n'.tr(namedArgs: {'amount': _money(item.stockValue)}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Sp.sm),
            Row(
              children: [
                Expanded(child: _Stat(label: 'sales.stat_price'.tr(), value: _money(item.salePrice))),
                const SizedBox(width: Sp.x6),
                Expanded(child: _Stat(label: 'sales.stat_cost'.tr(), value: _money(item.costAvg))),
                const SizedBox(width: Sp.x6),
                Expanded(
                  child: _Stat(
                    label: 'sales.stat_margin'.tr(),
                    value: _signedMoney(item.margin),
                    color: item.margin < 0 ? AppColors.error : AppColors.success,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Sp.sm),
            // أربعة أزرار بأسمائها: صفٌّ واحد حين يتّسع، وإلّا صفّان (لا اسمٌ مقصوص على ٣٢٠)
            LayoutBuilder(builder: (context, c) {
              final buttons = [
                _TileButton(
                  icon: LucideIcons.packagePlus300,
                  label: 'sales.stock_btn'.tr(),
                  tooltip: 'sales.stock'.tr(),
                  locked: locked,
                  lockMessage: lockMessage,
                  onTap: onStock,
                ),
                _TileButton(
                  icon: LucideIcons.pencil300,
                  label: 'sales.edit'.tr(),
                  tooltip: 'sales.edit'.tr(),
                  locked: locked,
                  lockMessage: lockMessage,
                  onTap: onEdit,
                ),
                _TileButton(
                  icon: LucideIcons.history300,
                  label: 'sales.moves'.tr(),
                  tooltip: 'sales.moves'.tr(),
                  locked: false,
                  onTap: onMoves,
                ),
                _TileButton(
                  key: ValueKey('sales-item-label-${item.id}'),
                  icon: LucideIcons.printer300,
                  label: tl('ملصق'),
                  tooltip: tl('طباعة ملصق بالباركود'),
                  locked: false,
                  onTap: onLabel,
                ),
              ];
              Widget row(List<Widget> bs) => Row(
                    children: [
                      for (var i = 0; i < bs.length; i++) ...[
                        if (i > 0) const SizedBox(width: Sp.x6),
                        Expanded(child: bs[i]),
                      ],
                    ],
                  );
              if (c.maxWidth >= 440) return row(buttons);
              return Column(
                children: [
                  row(buttons.sublist(0, 2)),
                  const SizedBox(height: Sp.x6),
                  row(buttons.sublist(2)),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// خانة رقمٍ صغيرة بالبطاقة: العنوان فوق، والمبلغ تحته بسطرٍ واحد يصغر ولا يُقصّ.
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.color});
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.micro(color: AppColors.textMid),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              maxLines: 1,
              style: AppType.labelBold(color: color ?? AppColors.textHi),
            ),
          ),
        ],
      ),
    );
  }
}

/// زرّ البطاقة بأيقونته واسمه — مقفلٌ بمكانه بلا صلاحيّة الموادّ.
class _TileButton extends StatelessWidget {
  const _TileButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.locked,
    required this.onTap,
    this.lockMessage,
  });
  final IconData icon;
  final String label;
  final String tooltip;
  final bool locked;
  final VoidCallback onTap;
  final String? lockMessage;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = locked ? LockedStyle.glyph : AppColors.textBody;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: locked ? LockedStyle.box : AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.md),
          onTap: locked ? () => showNoPermission(context, action: true, message: lockMessage) : onTap,
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: Sp.x6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(locked ? LucideIcons.lock300 : icon, size: 15, color: fg),
                const SizedBox(width: Sp.xs),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.labelBold(color: fg),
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

/// شارة «عطلان N» على المادّة — تفتح حسمها، ومقفلةٌ بمكانها بلا صلاحيّة الموادّ.
class _DefectiveChip extends StatelessWidget {
  const _DefectiveChip({required this.item, required this.locked, required this.onTap, this.lockMessage});
  final SaleItem item;
  final bool locked;
  final VoidCallback onTap;
  final String? lockMessage;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const tone = AppTone.warning;
    return Material(
      color: tone.softBg,
      borderRadius: BorderRadius.circular(R.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.sm),
        onTap: locked ? () => showNoPermission(context, action: true, message: lockMessage) : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(locked ? LucideIcons.lock300 : LucideIcons.wrench300, size: 12, color: tone.onSoft),
              const SizedBox(width: Sp.xxs),
              Text(
                'sales.defective_chip_n'.tr(namedArgs: {'qty': saleQtyText(item.qtyDefective, item.unit)}),
                style: AppType.micro(color: tone.onSoft).copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// حقلٌ نصّيّ بصندوق الشيت.
class _SheetText extends StatelessWidget {
  const _SheetText({
    required this.controller,
    required this.icon,
    this.hint,
    this.maxLength = 100,
    this.keyboardType,
    this.ltr = false,
    this.onChanged,
    this.enabled = true,
  });
  final TextEditingController controller;
  final IconData icon;
  final String? hint;
  final int maxLength;
  final TextInputType? keyboardType;
  final bool ltr;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SheetBox(
      icon: icon,
      child: TextField(
        controller: controller,
        enabled: enabled,
        style: AppType.input(),
        maxLength: maxLength,
        keyboardType: keyboardType,
        textDirection: ltr ? TextDirection.ltr : null,
        onChanged: onChanged,
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
          hintText: hint,
          hintStyle: AppType.input(color: AppColors.textPlaceholder),
        ),
      ),
    );
  }
}

/// حقل مبلغٍ صحيح بالدينار — باختصار الآلاف كبقيّة حقول المال (٢٥ ⇒ ٢٥,٠٠٠ عند الخروج؛ المالك ٢٣ أكتوبر: «ماتتقبل قيم
/// الالف … يطلع رقم بدون اصفار»)، إلّا [shorthand] = false (المتر: سعره دون الألف شائع)؛ و«خلّيه 250» لمبلغٍ حقيقيّ دون الألف.
/// بخطّ الحقول العاديّة وإطارها ([SheetBox] بأيقونة) — فيتساوى ارتفاعه مع الكمّيّة والاسم جنبه («غير متناسق بالحجم»).
class _MoneyField extends StatelessWidget {
  const _MoneyField({required this.controller, required this.onValue, this.enabled = true, this.shorthand = true});
  final TextEditingController controller;
  final ValueChanged<int> onValue;
  final bool enabled;
  final bool shorthand;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SheetBox(
      icon: LucideIcons.banknote300,
      child: AmountTextField(
        controller: controller,
        currency: kCurrencyCode,
        shorthand: shorthand,
        allowExact: true,
        compact: true,
        enabled: enabled,
        onValue: onValue,
      ),
    );
  }
}

// ═══════════════════════════ بيع جديد ═══════════════════════════

class _CartLine {
  _CartLine(this.item)
      : qty = TextEditingController(text: '1'),
        price = TextEditingController(text: AmountShorthand.format(item.salePrice.round()));
  final SaleItem item;
  final TextEditingController qty;
  final TextEditingController price;
  int priceValue = 0;

  void dispose() {
    qty.dispose();
    price.dispose();
  }
}

/// «بيع مادّة» للمشترك من صفحته (المالك ٢٣ أكتوبر: «من صفحه المشتركين … الكه زر بيع ماده للمشترك»): «بيع جديد» نفسه
/// والمشترك مختارٌ مسبقاً. الموادّ تُجلب هنا؛ بلا مادّةٍ فعّالة (أو المبيعات مطفأة) يقول ذلك ولا يفتح. بعد البيع: دين المشترك
/// والرئيسيّة يتحدّثان ([SubscriberEvents.notifyChange]). ⇒ `true` إن سُجّل بيع.
///
/// «كل الشركات» (٨ نوفمبر — المالك: «مجاي اكدر ابيع… بس لشركه وحده»): [companyKey] شركة المشترك ⇒ البيع موجَّهٌ لها ككلّ كتابات
/// المشترك في الوضع (MergedOps): موادّها ومخزونها ودين المشترك على سيرفرها، والمشترك بمرجع نافذته ([SalesApi.sell] يقرؤه
/// أوّلاً). خلف sales_routed: ردّ موادّها بلا routed_writes ⇒ يُقال السبب ولا يُفتح. null = **المفتوحة صراحةً** (مشتركٌ بلا مفتاح:
/// من إشعارٍ أو الجرس أو طلبٍ أو تذكرة — ٩ نوفمبر، مراجعة 179: كان يرث شركة قسم المبيعات المختارة فيبيع موادّها لمشتركٍ برقمه
/// فيها). كلّ نداءٍ في الشيت يحملها صراحةً — لا وجهة مشتركة تُضبط وتُعاد.
Future<bool> showSellToSubscriber(
  BuildContext context, {
  required String idx,
  required String username,
  String name = '',
  String? phone,
  required String? companyKey,
}) async {
  final r = await SalesApi.items(companyKey: companyKey);
  if (!context.mounted) return false;
  final page = r.page;
  if (page == null) {
    showSheetSnack(context, r.error ?? 'sales.load_failed'.tr(), isError: true);
    return false;
  }
  final companyName = companyKey == null ? null : (MergedMode.companyOf(companyKey)?.name ?? '—');
  if (companyName != null && page.enabled && page.routedWrites != true) {
    showSheetSnack(context, 'sales.merged_readonly'.trm(args: [companyName]));
    return false;
  }
  if (!page.enabled) {
    showSheetSnack(context, (companyName != null ? 'sales.merged_off' : 'sales.off').tr());
    return false;
  }
  if (page.active.isEmpty) {
    showSheetSnack(context, 'sales.add_item_first'.tr());
    return false;
  }
  final done = await _showSheet(
    context,
    _NewSaleSheet(
      items: page.active,
      initial: _Hit(idx: idx, username: username, name: name, phone: phone),
      company: companyName,
      companyKey: companyKey,
    ),
  );
  if (done == true) SubscriberEvents.notifyChange();
  return done == true;
}

/// الكمّيّة والسعر في «بيع جديد» جنباً إلى جنب حين يتّسع سطرهما لأطول مبلغٍ معقول (9,999,999) وكمّيّةٍ بكسر (9999.5) بخطّ الحقول ومقياس
/// تكبير الهاتف — وإلّا السعر تحت الكمّيّة بعرض السطر كلّه. المالك (٢٣ نوفمبر): «صلّح خانة السعر ببيع جديد» — على 320 كانت «45,000»
/// تظهر «45,00»: الخانة ثلاثة أخماس السطر، ومنها حشوة [SheetBox] (15 وحدّ 1 بكلّ جهة) وأيقونته (18) وفاصلها، ثمّ في
/// [AmountTextField] «د.ع» (بخطّ 13) وزرّ المسح (16) بفاصليهما — فلا يبقى للرقم إلّا نحو 48px. القرار بنصٍّ ثابت لا بما كُتب:
/// لا ينقلب الترتيب أثناء الكتابة.
@visibleForTesting
bool saleQtyPriceSideBySide(BuildContext context, double width) {
  final scaler = MediaQuery.textScalerOf(context);
  double textW(String s, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  const box = 2 * (15 + 1) + 18 + Sp.sm; // SheetBox: الحشوة والحدّ والأيقونة وفاصلها
  const caret = 3.0 + 4.0; // هامش المؤشّر في الحقل (3) + هامش أمان
  // خطّ الحقل كما يرسمه TextField: خطّ الثيم (bodyLarge في M3 — فيه تباعد الحروف) مدموجاً بـAppType.input، و«د.ع» بخطّ النصّ المحيط.
  final theme = Theme.of(context);
  final base = (theme.useMaterial3 ? theme.textTheme.bodyLarge : theme.textTheme.titleMedium) ?? const TextStyle();
  final input = base.merge(AppType.input());
  final label = DefaultTextStyle.of(context).style.merge(AppType.input().copyWith(fontSize: 13));
  final price = box + textW('9,999,999', input) + caret + Sp.sm + textW(kCurrencyCode, label) + Sp.sm + 16;
  final qty = box + textW('9999.5', input) + caret;
  final avail = width - Sp.sm;
  return avail * 3 / 5 >= price && avail * 2 / 5 >= qty;
}

/// «نقداً / على دين المشترك» جنباً إلى جنب حين تتّسع كلّ تسميةٍ بأيقونتها لحصّتها من السطر بخطّ الهاتف ومقياس تكبيره (المختارة أعرض: w700)
/// — وإلّا الخياران تحت بعضهما بعرض السطر. المالك (٢٣ نوفمبر): «اي صلّحها هم» — على 320 ×1.2 كانت «على دين المشترك» تظهر «على دين المش…»
/// ([SheetSegmented]: أيقونة 18 وفاصلها 6 وحدّ المختارة 1.5 بكلّ جهة، والتسمية سطرٌ واحد بنقاط).
@visibleForTesting
bool saleSegmentsFit(BuildContext context, double width, List<String> labels) {
  if (labels.isEmpty) return true;
  final scaler = MediaQuery.textScalerOf(context);
  final style = DefaultTextStyle.of(context).style.merge(AppType.input().copyWith(fontWeight: FontWeight.w700));
  final share = (width - Sp.sm * (labels.length - 1)) / labels.length;
  for (final l in labels) {
    final tp = TextPainter(
      text: TextSpan(text: l, style: style),
      textDirection: TextDirection.rtl,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final need = 18 + Sp.x6 + tp.width + 2 * BW.selected + 6; // +6 هامش أمان
    tp.dispose();
    if (need > share) return false;
  }
  return true;
}

class _Hit {
  const _Hit({required this.idx, required this.username, required this.name, this.phone});
  final String idx;
  final String username;
  final String name;
  final String? phone;
}

class _NewSaleSheet extends StatefulWidget {
  const _NewSaleSheet({
    required this.items,
    this.initial,
    this.company,
    required this.companyKey,
    this.initialLines,
    this.onSold,
    this.initialPaidVia,
  });
  final List<SaleItem> items;

  /// «متجر الوكيل»: المادّة والكمّيّة والسعر من طلب المشترك — تُعدَّل قبل البيع كأيّ سطر.
  final List<({SaleItem item, num qty, int price})>? initialLines;

  /// بعد بيعٍ سُجّل (ولو مكرّراً محفوظاً) — طلب المتجر يُغلق برقمه.
  final void Function(Sale sale)? onSold;

  /// شركة البيع كما كانت لحظة فتح الشيت (null = المفتوحة) — البحث والبيع لها صراحةً مهما تبدّل تحته.
  final String? companyKey;

  /// «كل الشركات»: اسم الشركة الموجَّه لها البيع (موادّها ودين مشتركها عليها) — يُقال في رأس الشيت؛ null = المفتوحة كما كانت.
  final String? company;

  /// «بيع مادّة» من صفحة المشترك: الزبون مختارٌ مسبقاً، والدفع على دينه إن ملك «إضافة دين» (والتأكيد قبل الإرسال كما هو).
  final _Hit? initial;

  /// «بيعٌ بحوالة» (٢٧ نوفمبر): طلب متجرٍ مدفوعٍ بحوالة ⇒ «استلمته» معبّأ بطريقته (الدفع «نقداً»، يُغيَّر لكاش) حين يقبله الخادم
  /// للصفحة (`probe.transfer`)؛ البيع العاديّ (null) كما كان حرفاً.
  final PaidVia? initialPaidVia;

  @override
  State<_NewSaleSheet> createState() => _NewSaleSheetState();
}

class _NewSaleSheetState extends State<_NewSaleSheet> {
  final _lines = <_CartLine>[];
  final _walkName = TextEditingController();
  final _walkPhone = TextEditingController();
  final _note = TextEditingController();
  final _term = TextEditingController();
  String _ref = SalesApi.newClientRef();
  late bool _subscriber = widget.initial != null;
  late bool _debt = widget.initialPaidVia == null && widget.initial != null && _canDebt;

  /// «بيعٌ بحوالة»: «استلمته» ظاهر (الخادم يقبله للصفحة)، أو ملاحظة «غير مفعّل ⇒ كاش» (ردٌّ صريح بلا حوالة، أو رفضٌ بعد الفتح).
  bool _twOn = false;
  bool _twOffNote = false;

  /// «كل الشركات» (١١ ديسمبر): شركةٌ معروضة غير المفتوحة — يُسأل خادمها هي؛ والسؤال جارٍ ⇒ لا سطر «يُسجَّل كاشاً» قبل جوابه.
  late bool _twAsking = widget.initialPaidVia != null && TransferPay.routable(widget.companyKey);

  /// أسماء «أخرى» عند شركة البيع الموجَّه (أسماء المفتوحة لا تُعرض على مال غيرها).
  List<String> _twNames = const [];
  late PaidVia _paidVia = widget.initialPaidVia ?? PaidVia.cash;
  late _Hit? _picked = widget.initial;
  List<_Hit> _hits = const [];
  bool _searching = false;
  Timer? _debounce;
  bool _busy = false;
  bool _confirmDebt = false;

  /// آخر إرسالٍ بلا حكمٍ من الخادم: البيع ربّما سُجّل ⇒ السلّة مقفلة و«أعد
  /// الإرسال» بالمرجع نفسه (لا يتكرّر البيع ولا الدين).
  String? _ambiguous;

  /// «تاريخ العمليّة» (٥ ديسمبر): البيع ونقده ومخزونه — ودينه إن كان على الدين — بتاريخٍ سابق حين يفتحه الخادم للصفحة.
  /// بيعٌ موجَّه لشركةٍ أخرى (١٧ ديسمبر — الخادم moneyopts_routed): بقدرة شركته هي، والحقل حين يعلن خادمها كتابته الموجَّهة. الشيت
  /// يُفتح لكلّ بيع ⇒ «الآن» من جديد.
  OpDateChoice _opDate = OpDateChoice.now;
  OpDateCap? _rowOpCap;
  OpDateCap get _opCap => widget.companyKey == null ? OpDate.cap.value : (_rowOpCap ?? OpDateCap.off);
  bool get _opOn => _opCap.can;

  bool get _canDebt => Perms.has('subscribers.add_debt');
  bool get _locked => _busy || _ambiguous != null;

  @override
  void initState() {
    super.initState();
    for (final l in widget.initialLines ?? const <({SaleItem item, num qty, int price})>[]) {
      if (_lines.any((x) => x.item.id == l.item.id)) continue;
      final c = _CartLine(l.item)..priceValue = l.price;
      c.qty.text = _qty(l.qty);
      c.price.text = AmountShorthand.format(l.price);
      _lines.add(c);
    }
    // «بيعٌ بحوالة» المسبق: للصفحة المفتوحة، ولشركةٍ بمفتاحها يعرف خادمها «الحوالات» (ساس فور وايرث لنك) حين يعلنه هو
    if (widget.initialPaidVia != null && (widget.companyKey == null || _twAsking)) unawaited(_loadTw());
    if (widget.companyKey == null) {
      unawaited(OpDate.refresh());
    } else {
      unawaited(_loadRowOpCap(widget.companyKey!));
    }
  }

  /// قدرة «تاريخ العمليّة» لشركة البيع الموجَّه — تصل فيُبنى الحقل.
  Future<void> _loadRowOpCap(String key) async {
    final c = await OpDateApi.capabilityFor(key);
    if (!mounted) return;
    setState(() => _rowOpCap = c ?? OpDateCap.off);
  }

  /// هل يقبل الخادم البيع بحوالة لهذه الصفحة؟ تعذّر القراءة ⇒ لا شيء (كاشٌ كما كان، بلا ملاحظةٍ لا نعرف صحّتها).
  Future<void> _loadTw() async {
    final key = widget.companyKey;
    final p = await SalesApi.probe(companyKey: key);
    if (!mounted) return;
    if (key != null) {
      // شركةٌ موجَّهة: «استلمته» حين يعلنها خادمها صراحةً وحده؛ خادمٌ أقدم أو مفتاحٌ مطفأ أو تعذّرٌ ⇒ كاشٌ بسطره الصريح (كما كان)
      final on = p != null && p.transferAvailable && p.transferRoutedWrites == true;
      setState(() {
        _twAsking = false;
        _twOn = on;
        _twNames = on ? p.transferNames : const [];
        if (!on) _paidVia = PaidVia.cash;
      });
      return;
    }
    if (p == null) return;
    if (p.transferNames.isNotEmpty) TransferPay.recentOthers.value = p.transferNames;
    setState(() {
      _twOn = p.transferAvailable;
      _twOffNote = !p.transferAvailable;
      if (!_twOn) _paidVia = PaidVia.cash;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final l in _lines) {
      l.dispose();
    }
    _walkName.dispose();
    _walkPhone.dispose();
    _note.dispose();
    _term.dispose();
    super.dispose();
  }

  num? _qtyOf(_CartLine l) => parseSaleQty(l.qty.text);

  bool _over(_CartLine l) {
    final q = _qtyOf(l);
    return q != null && q > l.item.qty;
  }

  bool _lineOk(_CartLine l) => _qtyOf(l) != null && l.priceValue > 0 && !_over(l);

  /// كالخادم: مجموع السطر = round(السعر × الكمّيّة) بالدينار.
  int get _total => _lines.fold<int>(0, (s, l) => s + (_lineOk(l) ? (_qtyOf(l)! * l.priceValue).round() : 0));

  num get _estProfit =>
      _lines.fold<num>(0, (s, l) => s + (_lineOk(l) ? _qtyOf(l)! * (l.priceValue - l.item.costAvg) : 0));

  bool get _ready =>
      !_busy &&
      _lines.isNotEmpty &&
      _lines.every(_lineOk) &&
      _total > 0 &&
      (!_subscriber || _picked != null) &&
      (!_debt || (_subscriber && _picked != null && _canDebt)) &&
      (!_twOn || _debt || _paidVia.valid) &&
      // «تاريخ العمليّة»: مستقبلٌ أو أقدم من الحدّ لا يُرسل
      (!_opOn || OpDate.problemOf(_opDate, _opCap.maxDays, closed: _opCap.closed) == null);

  /// «بيعٌ بالمسح» (١٩ ديسمبر): القارئ والنافذة مفتوحة يضيف مادّة الكود للسلّة، أو قطعةً لسطرها إن كانت فيها.
  void _onScan(String c) {
    if (_locked) return;
    final it = SaleCategoryTree.findByCode(widget.items, c);
    if (it == null) {
      showSheetSnack(context, tl('الكود {0} لا يطابق مادّةً فعّالة', [SaleCategoryTree.codeInText(c)]), isError: true);
      return;
    }
    final i = _lines.indexWhere((l) => l.item.id == it.id);
    if (i < 0) {
      _addItem(it);
      return;
    }
    final l = _lines[i];
    setState(() {
      l.qty.text = _qty((parseSaleQty(l.qty.text) ?? 0) + 1);
      _confirmDebt = false;
    });
  }

  void _addItem(SaleItem it) {
    if (_lines.any((l) => l.item.id == it.id)) return;
    setState(() {
      _lines.add(_CartLine(it)..priceValue = it.salePrice.round());
      _confirmDebt = false;
    });
  }

  void _onTerm(String v) {
    _debounce?.cancel();
    final t = v.trim();
    if (t.length < 2) {
      setState(() {
        _hits = const [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(t));
  }

  Future<void> _search(String t) async {
    setState(() => _searching = true);
    final rows = await SalesApi.searchSubscribers(t, companyKey: widget.companyKey);
    if (!mounted || _term.text.trim() != t) return;
    setState(() {
      _searching = false;
      _hits = rows
          .map((r) => _Hit(idx: r.idx, username: r.username, name: r.name, phone: r.phone))
          .toList();
    });
  }

  Future<void> _submit() async {
    if (!_ready) return;
    if (_debt && !_confirmDebt) {
      setState(() => _confirmDebt = true);
      return;
    }
    setState(() => _busy = true);
    final picked = _picked;
    // «الآن» لا يُرسل شيئاً. إعادة الإرسال بالمرجع نفسه تُرجع البيع المحفوظ بتاريخه.
    final opAt = _opOn ? OpDate.opAtOf(_opDate) : null;
    final r = await SalesApi.sell(
      clientRef: _ref,
      payment: _debt ? 'debt' : 'cash',
      lines: [
        for (final l in _lines) SaleLineInput(itemId: l.item.id, qty: _qtyOf(l)!, unitPrice: l.priceValue),
      ],
      customer: _subscriber && picked != null
          ? {
              'kind': 'subscriber',
              'idx': picked.idx,
              'username': picked.username,
              if (picked.name.isNotEmpty) 'name': picked.name,
              if (picked.phone != null) 'phone': picked.phone,
            }
          : {
              'kind': 'walkin',
              if (_walkName.text.trim().isNotEmpty) 'name': _walkName.text.trim(),
              if (_walkPhone.text.trim().isNotEmpty) 'phone': _walkPhone.text.trim(),
            },
      note: _note.text.trim(),
      companyKey: widget.companyKey,
      paidVia: _twOn && !_debt ? _paidVia : null,
      opAt: opAt,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    final s = r.sale;
    if (r.ok && s != null) {
      final msg = r.duplicate
          ? 'sales.duplicate'.tr(namedArgs: {'id': '${s.id}'})
          : s.isDebt
              ? 'sales.sold_debt'.tr(namedArgs: {
                  'id': '${s.id}',
                  'amount': _money(s.total),
                  'user': s.username ?? s.customerLabel,
                })
              : s.viaLabel != null
                  ? 'sales.sold_tw'.tr(namedArgs: {
                      'id': '${s.id}',
                      'amount': _money(s.total),
                      'via': s.viaLabel!,
                      'profit': _signedMoney(s.profit),
                    })
                  : 'sales.sold_cash'.tr(namedArgs: {
                      'id': '${s.id}',
                      'amount': _money(s.total),
                      'profit': _signedMoney(s.profit),
                    });
      // «إصدار فاتورة» مفعَّلاً ⇒ تُطبع الآن (لا للبيع المكرَّر)؛ ونتيجتها على الصفحة الأمّ — النافذة تُغلق.
      if (PrintPrefs.saleInvoice.value && !r.duplicate) {
        final host = Navigator.of(context, rootNavigator: true).context;
        // بهويّة شركة البيع (تصميمها واسم محلّها و«أصدره») — كإعادة طبعها من قائمتها؛ null = المفتوحة (التحقّق الثاني من 179)
        unawaited(SalePrint.printReceipt(s, companyKey: widget.companyKey).then((p) {
          if (host.mounted) showPrintResult(host, p);
        }));
      }
      showSheetSnack(context, r.duplicate ? msg : msg + OpDate.doneSuffix(opAt));
      widget.onSold?.call(s);
      Navigator.of(context).pop(true);
      return;
    }
    if (r.keepRef) {
      // المرجع يبقى: إعادة الإرسال تُرجع البيع المحفوظ إن سُجّل.
      setState(() => _ambiguous = r.code == 'IN_PROGRESS' ? (r.message ?? 'sales.ambiguous'.tr()) : 'sales.ambiguous'.tr());
      return;
    }
    if (r.code == 'OUTCOME_UNKNOWN') {
      // البيع محفوظٌ «غير مؤكَّد» والكمّيّة محجوزة: يُحسم من القائمة.
      showSheetSnack(context, r.message ?? 'sales.ambiguous'.tr(), isError: true, duration: const Duration(seconds: 8));
      Navigator.of(context).pop(true);
      return;
    }
    // حكمٌ واضح (لم يُسجَّل، أو «لم يُضَف الدين» وأُعيدت الكمّيّة) ⇒ مرجعٌ جديد.
    setState(() {
      _ref = SalesApi.newClientRef();
      _confirmDebt = false;
      // أُطفئ «البيع بحوالة» بعد فتح النافذة ⇒ «استلمته» يختفي على كاشٍ ظاهر (الضغطة التالية بعلمه)
      if (r.code == 'SALE_TRANSFER_OFF') {
        _twOn = false;
        _twOffNote = true;
        _paidVia = PaidVia.cash;
      }
    });
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
  }

  @override
  Widget build(BuildContext context) => BarcodeScanScope(enabled: !_locked, onScan: _onScan, child: _sheet(context));

  Widget _sheet(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final available = widget.items.where((i) => !_lines.any((l) => l.item.id == i.id)).toList();
    final total = _total;
    final String label;
    if (_ambiguous != null) {
      label = 'sales.resend'.tr();
    } else if (_debt) {
      label = _confirmDebt
          ? 'sales.confirm_n'.tr(namedArgs: {'amount': _money(total)})
          : 'sales.sell_debt_n'.tr(namedArgs: {'amount': total > 0 ? _money(total) : ''});
    } else if (_twOn && !_paidVia.isCash) {
      label = 'sales.sell_tw_n'.tr(namedArgs: {'via': tl('حوالة {0}', [_paidVia.label]), 'amount': total > 0 ? _money(total) : ''});
    } else {
      label = 'sales.sell_cash_n'.tr(namedArgs: {'amount': total > 0 ? _money(total) : ''});
    }
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.shoppingCart300,
        title: 'sales.sell_title'.tr(),
        subtitle: widget.company == null ? 'sales.sell_subtitle'.tr() : 'sales.sell_for'.tr(args: [widget.company!]),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        label: label.trim(),
        icon: LucideIcons.shoppingCart300,
        color: _debt ? AppColors.warningFill : null,
        enabled: _ready,
        busy: _busy,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: 'sales.f_items'.tr(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final l in _lines) ...[
                  _cartLine(l),
                  const SizedBox(height: Sp.sm),
                ],
                if (available.isNotEmpty && !_locked) _itemPicker(available, more: _lines.isNotEmpty),
                if (!_locked && CameraScan.available)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: CameraScanButton(key: const ValueKey('sale-camera-scan'), onCode: _onScan),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'sales.f_customer'.tr(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSegmented(
                  labels: ['sales.walkin_tab'.tr(), 'sales.subscriber_tab'.tr()],
                  selectedIndex: _subscriber ? 1 : 0,
                  onSelect: (i) {
                    if (_locked) return;
                    setState(() {
                      _subscriber = i == 1;
                      if (!_subscriber) _debt = false;
                      _confirmDebt = false;
                    });
                  },
                ),
                const SizedBox(height: Sp.sm),
                if (!_subscriber) ...[
                  _SheetText(controller: _walkName, icon: LucideIcons.user300, hint: 'sales.f_name_opt'.tr(), enabled: !_locked),
                  const SizedBox(height: Sp.sm),
                  _SheetText(
                    controller: _walkPhone,
                    icon: LucideIcons.phone300,
                    hint: 'sales.f_phone_opt'.tr(),
                    maxLength: 20,
                    keyboardType: TextInputType.phone,
                    ltr: true,
                    enabled: !_locked,
                  ),
                ] else if (_picked != null)
                  _pickedBox(_picked!)
                else
                  _subscriberSearch(),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'sales.f_payment'.tr(),
            footnote: !_subscriber
                ? 'sales.debt_needs_sub'.tr()
                : !_canDebt
                    ? 'sales.debt_needs_perm'.tr()
                    : _debt
                        ? 'sales.debt_hint'.tr()
                        : null,
            child: LayoutBuilder(builder: (context, c) {
              final labels = ['sales.pay_cash'.tr(), 'sales.pay_debt'.tr()];
              final icons = [LucideIcons.wallet300, _canDebt ? LucideIcons.handCoins300 : LucideIcons.lock300];
              final sel = _debt ? 1 : 0;
              void pick(int i) {
                if (_locked) return;
                if (i == 1 && (!_subscriber || !_canDebt)) return;
                setState(() {
                  _debt = i == 1;
                  _confirmDebt = false;
                });
              }

              if (saleSegmentsFit(context, c.maxWidth, labels)) {
                return SheetSegmented(
                  key: const ValueKey('sale-pay-row'),
                  labels: labels,
                  icons: icons,
                  selectedIndex: sel,
                  onSelect: pick,
                );
              }
              // ضيّق (320 بخطٍّ مكبَّر): الخياران تحت بعضهما بعرض السطر — التسمية كاملةً بأيقونتها، والقفل بمكانه
              return Column(
                key: const ValueKey('sale-pay-stacked'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < labels.length; i++) ...[
                    if (i > 0) const SizedBox(height: Sp.sm),
                    SheetSegmented(
                      labels: [labels[i]],
                      icons: [icons[i]],
                      selectedIndex: sel == i ? 0 : -1,
                      onSelect: (_) => pick(i),
                    ),
                  ],
                ],
              );
            }),
          ),
          if (_twOn && !_debt) ...[
            const SizedBox(height: Sp.md),
            PaidViaPicker(
              key: const ValueKey('sale-paid-via'),
              value: _paidVia,
              recentOthers: widget.companyKey == null ? null : _twNames,
              enabled: !_locked,
              onChanged: (v) => setState(() => _paidVia = v),
            ),
          ] else if (!_debt && widget.initialPaidVia != null && (_twOffNote || (widget.companyKey != null && !_twAsking))) ...[
            const SizedBox(height: Sp.sm),
            Text(
              // شركةٌ معروضة غير المفتوحة («كل الشركات») لم يعلن خادمها «البيع بحوالة» من هنا ⇒ يُقال صراحةً أنّه كاش، لا بصمت
              widget.companyKey != null
                  ? mergedWord(
                      tl('الطلب مدفوعٌ بحوالة {0} — «البيع بحوالة» من صفحة الشركة نفسها؛ من هنا يُسجَّل كاشاً ويدخل الصندوق.', [widget.initialPaidVia!.label]),
                      tl('الطلب مدفوعٌ بحوالة {0} — «البيع بحوالة» من الصفحة نفسها؛ من هنا يُسجَّل كاشاً ويدخل الصندوق.', [widget.initialPaidVia!.label]),
                    )
                  : 'sales.tw_off_note'.tr(namedArgs: {'via': widget.initialPaidVia!.label}),
              key: const ValueKey('sale-tw-off'),
              style: AppType.muted(color: AppColors.textHint),
            ),
          ],
          const SizedBox(height: Sp.lg),
          _SheetText(controller: _note, icon: LucideIcons.fileText300, hint: 'sales.f_note_opt'.tr(), maxLength: 200, enabled: !_locked),
          ValueListenableBuilder<OpDateCap>(
              valueListenable: OpDate.cap,
              builder: (context, openCap, _) {
                final cap = widget.companyKey == null ? openCap : (_rowOpCap ?? OpDateCap.off);
                return !cap.enabled
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: Sp.lg),
                      child: OpDatePicker(
                        key: const ValueKey('sale-op-date'),
                        cap: cap,
                        value: _opDate,
                        kind: _debt ? OpDateKind.debt : OpDateKind.sale,
                        enabled: !_locked,
                        onChanged: (v) => setState(() => _opDate = v),
                      ),
                    );
              },
            ),
          const SizedBox(height: Sp.sm),
          // «إصدار فاتورة» — اختياريّ ويُحفظ على الجهاز؛ مفعَّلاً تُطبع الفاتورة بعد البيع بتصميم وصل النظام.
          ValueListenableBuilder<bool>(
            valueListenable: PrintPrefs.saleInvoice,
            builder: (_, on, __) => SheetSwitchRow(
              icon: LucideIcons.printer300,
              label: 'sales.issue_invoice'.tr(),
              footnote: 'sales.issue_invoice_note'.tr(),
              value: on,
              onChanged: PrintPrefs.setSaleInvoice,
            ),
          ),
          const SizedBox(height: Sp.md),
          SheetSummaryBox(label: 'sales.total'.tr(), value: _money(total)),
          const SizedBox(height: Sp.sm),
          SheetSummaryBox(
            label: 'sales.est_profit'.tr(),
            value: _signedMoney(_estProfit),
            valueColor: _estProfit < 0 ? AppColors.error : AppColors.success,
          ),
          if (_confirmDebt && _picked != null) ...[
            const SizedBox(height: Sp.md),
            _Banner(
              icon: LucideIcons.triangleAlert300,
              text: 'sales.confirm_debt'.tr(namedArgs: {'amount': _money(total), 'user': iso(_picked!.username)}),
            ),
          ],
          if (_ambiguous != null) ...[
            const SizedBox(height: Sp.md),
            _Banner(icon: LucideIcons.triangleAlert300, text: _ambiguous!),
          ],
        ],
      ),
    );
  }

  Widget _cartLine(_CartLine l) {
    final over = _over(l);
    final q = _qtyOf(l);
    return Container(
      padding: const EdgeInsets.all(Sp.sm),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: over ? AppColors.error : AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  iso(l.item.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                'sales.available_n'.tr(namedArgs: {'qty': saleQtyText(l.item.qty, l.item.unit)}),
                style: AppType.muted(color: over ? AppColors.error : AppColors.textMid).copyWith(fontSize: 11),
              ),
              if (!_locked)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(LucideIcons.x300, size: 16, color: AppColors.textMid),
                  onPressed: () => setState(() {
                    _lines.remove(l);
                    l.dispose();
                    _confirmDebt = false;
                  }),
                ),
            ],
          ),
          const SizedBox(height: Sp.xs),
          LayoutBuilder(builder: (context, c) {
            final qty = _SheetText(
              controller: l.qty,
              icon: LucideIcons.hash300,
              hint: saleUnitLabel(l.item.unit),
              maxLength: 12,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ltr: true,
              enabled: !_locked,
              onChanged: (_) => setState(() => _confirmDebt = false),
            );
            final price = _MoneyField(
              controller: l.price,
              enabled: !_locked,
              shorthand: l.item.unit != 'meter',
              onValue: (v) => setState(() {
                l.priceValue = v;
                _confirmDebt = false;
              }),
            );
            if (saleQtyPriceSideBySide(context, c.maxWidth)) {
              return Row(
                key: const ValueKey('sale-line-row'),
                children: [
                  Expanded(flex: 2, child: qty),
                  const SizedBox(width: Sp.sm),
                  Expanded(flex: 3, child: price),
                ],
              );
            }
            // ضيّق (هاتفٌ صغير أو خطٌّ مكبَّر): السعر تحت الكمّيّة بعرض السطر — لا رقمٌ مقصوص
            return Column(
              key: const ValueKey('sale-line-stacked'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [qty, const SizedBox(height: Sp.sm), price],
            );
          }),
          if (over)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text('sales.over_stock'.tr(), style: AppType.muted(color: AppColors.error).copyWith(fontSize: 11.5)),
            )
          else if (q != null && l.priceValue > 0)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text(
                '${'sales.total'.tr()} ${_money((q * l.priceValue).round())} · ${'sales.cost_avg_n'.tr(namedArgs: {'amount': _money(l.item.costAvg)})}',
                style: AppType.muted(color: l.priceValue < l.item.costAvg ? AppColors.error : AppColors.textMid)
                    .copyWith(fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Widget _itemPicker(List<SaleItem> available, {required bool more}) {
    return Material(
      color: AppColors.brandSoftBg,
      borderRadius: BorderRadius.circular(R.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.lg),
        onTap: () async {
          final it = await showAppSheet<SaleItem>(
            context: context,
            backgroundColor: Colors.transparent,
            barrierColor: AppColors.scrim,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => _ItemPickSheet(items: available),
          );
          if (it != null && mounted) _addItem(it);
        },
        child: SizedBox(
          height: 46,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.plus300, size: 16, color: AppColors.brand),
              const SizedBox(width: Sp.x6),
              Text(
                (more ? 'sales.pick_more' : 'sales.pick_item').tr(),
                style: AppType.label(color: AppColors.brand).copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pickedBox(_Hit h) {
    return SheetBox(
      icon: LucideIcons.user300,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  iso(h.name.isNotEmpty ? h.name : h.username),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.input(),
                ),
                Text(
                  h.username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (!_locked)
            TextButton(
              onPressed: () => setState(() {
                _picked = null;
                _confirmDebt = false;
              }),
              child: Text('sales.change'.tr()),
            ),
        ],
      ),
    );
  }

  Widget _subscriberSearch() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetSearchField(controller: _term, hint: 'sales.search_sub'.tr(), onChanged: _onTerm),
        if (_searching)
          const Padding(
            padding: EdgeInsets.all(Sp.md),
            child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else if (_hits.isNotEmpty) ...[
          const SizedBox(height: Sp.xs),
          for (final h in _hits)
            _PickRow(
              icon: LucideIcons.user300,
              title: iso(Sees.nameOf(h.name, h.username)),
              subtitle: Sees.usernames ? h.username : '',
              subtitleLtr: true,
              onTap: () => setState(() {
                _picked = h;
                _hits = const [];
                _term.clear();
              }),
            ),
        ] else if (_term.text.trim().length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: Sp.sm),
            child: Text('sales.no_sub'.tr(), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
          ),
      ],
    );
  }
}

/// صفٌّ قابلٌ للنقر داخل شيت — Material شفّاف تحته ليظهر أثر اللمس فوق خلفيّة الشيت
/// (ListTile يرسم على أقرب Material، وخلفيّة الشيت تحجبه).
class _PickRow extends StatelessWidget {
  const _PickRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.subtitleLtr = false,
    this.subtitleColor,
    this.enabled = true,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool subtitleLtr;
  final Color? subtitleColor;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 16, color: enabled ? AppColors.textMid : AppColors.textLow),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.label(color: enabled ? AppColors.textHi : AppColors.textLow)
                          .copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: subtitleLtr ? TextDirection.ltr : null,
                      style: AppType.muted(color: subtitleColor ?? AppColors.textMid).copyWith(fontSize: 11.5),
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

/// اختيار مادّة للبيع — النافدة لا تُختار.
class _ItemPickSheet extends StatefulWidget {
  const _ItemPickSheet({required this.items});
  final List<SaleItem> items;

  @override
  State<_ItemPickSheet> createState() => _ItemPickSheetState();
}

class _ItemPickSheetState extends State<_ItemPickSheet> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _q.text.trim().toLowerCase();
    final shown = s.isEmpty
        ? widget.items
        : widget.items.where((i) => i.name.toLowerCase().contains(s) || (i.code ?? '').toLowerCase().contains(s)).toList();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.boxes300,
        title: 'sales.pick_item_title'.tr(),
        subtitle: 'sales.pick_item_sub'.tr(),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSearchField(controller: _q, hint: 'sales.search_items'.tr(), onChanged: (_) => setState(() {})),
          const SizedBox(height: Sp.sm),
          for (final it in shown)
            _PickRow(
              icon: LucideIcons.package300,
              title: iso(it.name),
              subtitle: '${_money(it.salePrice)} · ${it.outOfStock ? 'sales.kpi_out'.tr() : saleQtyText(it.qty, it.unit)}',
              subtitleColor: it.outOfStock ? AppColors.error : null,
              enabled: !it.outOfStock,
              onTap: () => Navigator.of(context).pop(it),
            ),
          if (shown.isEmpty) _Notice(icon: LucideIcons.search300, text: 'sales.no_results'.tr()),
        ],
      ),
    );
  }
}

// ═══════════════════════════ الإلغاء والحسم ═══════════════════════════

class _VoidSheet extends StatefulWidget {
  const _VoidSheet({required this.sale, required this.companyKey});
  final Sale sale;

  /// شركة البيع لحظة فتح الشيت (null = المفتوحة).
  final String? companyKey;

  @override
  State<_VoidSheet> createState() => _VoidSheetState();
}

class _VoidSheetState extends State<_VoidSheet> {
  final _reason = TextEditingController();
  bool _busy = false;

  /// على الدين: رصيد المشترك وما سُدّد من البيع (بمسار الدين نفسه) — يُقرأ عند الفتح.
  VoidPreview? _pv;
  String? _pvError;
  bool _pvLoading = false;

  /// ما يصير بما سدّده المشترك: `credit` (رصيدٌ له) · `cash` (يُرجَع نقداً).
  String? _refund;

  Sale get _s => widget.sale;
  bool get _needsChoice => _pv != null && _pv!.needsChoice && _pv!.paid > 0;

  @override
  void initState() {
    super.initState();
    if (_s.isDebt) _loadPreview();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _loadPreview() async {
    setState(() {
      _pvLoading = true;
      _pvError = null;
    });
    final r = await SalesApi.voidPreview(_s.id, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() {
      _pvLoading = false;
      _pv = r.preview;
      _pvError = r.error;
      _refund = null;
    });
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    final choice = _s.isDebt && _needsChoice;
    final r = await SalesApi.voidSale(
      _s.id,
      _reason.text.trim(),
      refund: choice ? _refund : null,
      expectedPaid: choice ? _pv!.paid : null,
      companyKey: widget.companyKey,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final id = '${_s.id}';
      final msg = !_s.isDebt
          ? 'sales.voided'.tr(namedArgs: {'id': id})
          : choice && _refund == 'cash'
              ? 'sales.voided_cash'.tr(namedArgs: {'id': id, 'amount': _money(_pv!.paid)})
              : choice
                  ? 'sales.voided_credit'.tr(namedArgs: {'id': id, 'amount': _money(_pv!.paid)})
                  : 'sales.voided_debt'.tr(namedArgs: {'id': id});
      showSheetSnack(context, msg);
      Navigator.of(context).pop(true);
      return;
    }
    // محجوزٌ «غير مؤكَّد» بالقائمة، أو لم يصل حكم الخادم — لا إعادة عمياء: تُحدَّث القائمة.
    if (r.code == 'OUTCOME_UNKNOWN' || r.code == 'AMBIGUOUS') {
      showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
      Navigator.of(context).pop(true);
      return;
    }
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
    if (const {'SALE_PAID_PART', 'PAID_CHANGED', 'BALANCE_CHANGED'}.contains(r.code)) _loadPreview();
  }

  Widget _debtBody() {
    final pv = _pv;
    if (_pvError != null) {
      return Row(
        children: [
          Expanded(child: _Banner(icon: LucideIcons.triangleAlert300, text: _pvError!)),
          const SizedBox(width: Sp.sm),
          TextButton(onPressed: _loadPreview, child: Text('sales.void_retry'.tr())),
        ],
      );
    }
    if (pv == null || _pvLoading) {
      return Row(
        children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Sp.sm),
          Text('sales.void_reading'.tr(), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
        ],
      );
    }
    final remain = pv.total - pv.paid < 0 ? 0 : pv.total - pv.paid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'sales.void_balance_now'.tr(namedArgs: {'user': Sees.usernames ? iso(_s.username ?? _s.customerName ?? '—') : tl('المشترك')}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
                ),
              ),
              const SizedBox(width: Sp.sm),
              Text(
                _balanceText(pv.balance),
                style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        const SizedBox(height: Sp.md),
        if (_needsChoice) ...[
          Text(
            'sales.void_paid'.tr(namedArgs: {'amount': _money(pv.paid)}),
            style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, height: 1.6),
          ),
          const SizedBox(height: Sp.sm),
          _ChoiceCard(
            selected: _refund == 'credit',
            icon: LucideIcons.handCoins300,
            title: 'sales.void_credit'.tr(),
            subtitle: 'sales.void_credit_sub'.tr(namedArgs: {'amount': _money(pv.total), 'after': _balanceText(pv.afterCredit)}),
            onTap: () => setState(() => _refund = 'credit'),
          ),
          const SizedBox(height: Sp.sm),
          _ChoiceCard(
            selected: _refund == 'cash',
            icon: LucideIcons.wallet300,
            title: 'sales.void_cash'.tr(namedArgs: {'amount': _money(pv.paid)}),
            subtitle: 'sales.void_cash_sub'.tr(namedArgs: {'amount': _money(remain), 'after': _balanceText(pv.afterCash)}),
            onTap: () => setState(() => _refund = 'cash'),
          ),
        ] else
          Text(
            'sales.void_unpaid'.tr(namedArgs: {'amount': _money(pv.total), 'after': _balanceText(pv.afterCredit)}),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.6),
          ),
        const SizedBox(height: Sp.sm),
        Text(
          'sales.void_debt_info'.tr(),
          style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.6),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _s;
    final ready = !s.isDebt || (_pv != null && !_pvLoading);
    final canSubmit = _reason.text.trim().length >= 2 && ready && (!_needsChoice || _refund != null);
    final label = !s.isDebt
        ? 'sales.void_btn'.tr(namedArgs: {'amount': _money(s.total)})
        : _needsChoice && _refund == 'cash'
            ? 'sales.void_btn_refund'.tr(namedArgs: {'amount': _money(_pv!.paid)})
            : 'sales.void_btn_debt'.tr();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.undo2300,
        title: 'sales.void_title'.tr(namedArgs: {'id': '${s.id}'}),
        subtitle: '${_linesText(s.lines)} — ${_money(s.total)}${s.isDebt ? ' ${'sales.on_debt'.tr()}' : ''}',
        tint: AppColors.error,
        tintBg: AppColors.dangerSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: label,
        icon: LucideIcons.undo2300,
        color: AppColors.error,
        enabled: canSubmit,
        busy: _busy,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (s.isDebt)
            _debtBody()
          else
            Text(
              'sales.void_info'.tr(),
              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.6),
            ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: '${'sales.f_void_reason'.tr()} *',
            child: _SheetText(
              controller: _reason,
              icon: LucideIcons.fileText300,
              hint: 'sales.void_hint'.tr(),
              maxLength: 200,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
  }
}

/// مصدر ثمن الشراء — إجباريّ بلا اختيارٍ مسبق (قرار المالك ٢٣ أكتوبر): من الصندوق يُنقص صندوق التسوية
/// بثمنه، ومن خارجه لا. [amount] ثمن الكمّيّة إن عُرف.
class _PaidFromChoice extends StatelessWidget {
  const _PaidFromChoice({required this.value, required this.onChanged, this.amount});
  final String? value;
  final ValueChanged<String> onChanged;
  final num? amount;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final a = amount;
    return SheetSection(
      label: '${'sales.paid_from'.tr()} *',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ChoiceCard(
            selected: value == 'box',
            icon: LucideIcons.wallet300,
            title: 'sales.paid_box'.tr(),
            subtitle: a != null && a > 0
                ? 'sales.paid_box_sub_n'.tr(namedArgs: {'amount': _money(a)})
                : 'sales.paid_box_sub'.tr(),
            onTap: () => onChanged('box'),
          ),
          const SizedBox(height: Sp.sm),
          _ChoiceCard(
            selected: value == 'outside',
            icon: LucideIcons.boxes300,
            title: 'sales.paid_outside'.tr(),
            subtitle: 'sales.paid_outside_sub'.tr(),
            onTap: () => onChanged('outside'),
          ),
        ],
      ),
    );
  }
}

/// اختيارٌ واحد من بطاقات (ما يصير بما سدّده المشترك عند إلغاء البيع، مصدر ثمن الشراء، تالفٌ أم عطلان، وحسم العطلان).
class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const tone = AppTone.brand;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(R.lg),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? tone.softBg : null,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: selected ? tone.fill : AppColors.border, width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: selected ? tone.fill : AppColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(R.sm),
                ),
                child: Icon(icon, size: 16, color: selected ? AppColors.surface : AppColors.textMid),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: Sp.xxs),
                    Text(
                      subtitle,
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.5),
                    ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: Sp.sm),
                Icon(LucideIcons.circleCheck300, size: 18, color: tone.fill),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ResolveSheet extends StatefulWidget {
  const _ResolveSheet({required this.sale, required this.companyKey});
  final Sale sale;

  /// شركة البيع لحظة فتح الشيت (null = المفتوحة).
  final String? companyKey;

  @override
  State<_ResolveSheet> createState() => _ResolveSheetState();
}

class _ResolveSheetState extends State<_ResolveSheet> {
  bool? _armed;
  bool _busy = false;

  Future<void> _submit(bool applied) async {
    if (_armed != applied) {
      setState(() => _armed = applied);
      return;
    }
    setState(() => _busy = true);
    // إلغاءٌ على الدين لم يتأكّد إنقاص دينه ⇒ مساره (resolve-void)؛ وإلّا بيعٌ لم يتأكّد إضافة دينه.
    final isVoid = widget.sale.resolvesVoid;
    final r = isVoid
        ? await SalesApi.resolveVoid(widget.sale.id, applied: applied, companyKey: widget.companyKey)
        : await SalesApi.resolve(widget.sale.id, applied: applied, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final key = isVoid
          ? (applied ? 'sales.resolved_void_yes' : 'sales.resolved_void_no')
          : (applied ? 'sales.resolved_yes' : 'sales.resolved_no');
      showSheetSnack(context, key.tr(namedArgs: {'id': '${widget.sale.id}'}));
      Navigator.of(context).pop(true);
      return;
    }
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = widget.sale;
    final isVoid = s.resolvesVoid;
    final before = s.voidBalanceBefore ?? 0;
    final vDebt = s.voidDebt ?? 0;
    final vRefund = s.voidMode == 'cash' ? (s.voidRefund ?? 0) : 0;
    final info = isVoid
        ? 'sales.resolve_void_info'.tr(namedArgs: {'amount': _money(vDebt), 'user': Sees.usernames ? iso(s.username ?? '—') : tl('المشترك')})
        : 'sales.resolve_info'.tr(namedArgs: {'amount': _money(s.total), 'user': Sees.usernames ? iso(s.username ?? '—') : tl('المشترك')});
    final hints = isVoid
        ? '• ${'sales.resolve_void_yes_hint'.tr(namedArgs: {
            'after': _balanceText(before + vDebt),
            'refund': vRefund > 0 ? 'sales.resolve_void_refund'.tr(namedArgs: {'amount': _money(vRefund)}) : '',
          })}\n• ${'sales.resolve_void_no_hint'.tr(namedArgs: {'before': _balanceText(before)})}'
        : '• ${'sales.resolve_yes_hint'.tr()}\n• ${'sales.resolve_no_hint'.tr()}';
    final yes = isVoid ? 'sales.resolve_void_yes' : 'sales.resolve_yes';
    final no = isVoid ? 'sales.resolve_void_no' : 'sales.resolve_no';
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.triangleAlert300,
        title: (isVoid ? 'sales.resolve_void_title' : 'sales.resolve_title').tr(namedArgs: {'id': '${s.id}'}),
        subtitle: '${_linesText(s.lines)} — ${_money(s.total)}',
        tint: AppColors.warningFill,
        tintBg: AppColors.warningSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _armed == true ? '${yes}_confirm'.tr() : yes.tr(),
        icon: LucideIcons.circleCheck300,
        color: AppColors.successFill,
        busy: _busy && _armed == true,
        enabled: !_busy,
        onPressed: () => _submit(true),
        above: Padding(
          padding: const EdgeInsets.only(bottom: Sp.sm),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _submit(false),
              icon: Icon(LucideIcons.circleX300, size: 16, color: AppColors.error),
              label: Text(
                _armed == false ? '${no}_confirm'.tr() : no.tr(),
                style: AppType.label(color: AppColors.error).copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            info,
            style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, height: 1.6),
          ),
          const SizedBox(height: Sp.md),
          Text(
            hints,
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.7),
          ),
          if (_armed != null) ...[
            const SizedBox(height: Sp.md),
            _Banner(icon: LucideIcons.info300, text: 'sales.resolve_confirm'.tr()),
          ],
        ],
      ),
    );
  }
}

// ═══════════════════════════ الموادّ ═══════════════════════════

class _ItemSheet extends StatefulWidget {
  const _ItemSheet({this.item, required this.companyKey, this.cats, this.initialCode, this.initialCategory});
  final SaleItem? item;

  /// «الأفرع» (١٩ ديسمبر) — null ⇒ غير متاحة (لا حقل ولا يُرسل، ولا «ولّد كوداً»).
  final SaleCategoriesPage? cats;

  /// مادّةٌ جديدة من «نتيجة المسح»: كودها المقروء.
  final String? initialCode;

  /// مادّةٌ جديدة من فرعٍ مفتوح بالتصفّح.
  final int? initialCategory;

  /// شركة المادّة لحظة فتح الشيت (null = المفتوحة).
  final String? companyKey;

  @override
  State<_ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends State<_ItemSheet> {
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _price =
      TextEditingController(text: widget.item == null ? '' : AmountShorthand.format(widget.item!.salePrice.round()));
  late final _code = TextEditingController(text: widget.item?.code ?? widget.initialCode ?? '');
  late int? _catId = widget.item != null ? widget.item!.categoryId : widget.initialCategory;

  /// «ولّد كوداً»: مادّةٌ بلا كود تأخذ عند الحفظ كوداً داخليّاً من رقمها (MS-00041) يحفظه الخادم.
  bool _codeAuto = false;
  late final _note = TextEditingController(text: widget.item?.note ?? '');
  final _qty = TextEditingController();
  final _cost = TextEditingController();
  late String _unit = widget.item?.unit ?? 'piece';
  late bool _active = widget.item?.active ?? true;
  late int _priceValue = widget.item?.salePrice.round() ?? 0;
  int _costValue = 0;
  String? _paidFrom;
  bool _busy = false;

  bool get _isNew => widget.item == null;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _code.dispose();
    _note.dispose();
    _qty.dispose();
    _cost.dispose();
    super.dispose();
  }

  num? get _qtyValue => _qty.text.trim().isEmpty ? null : parseSaleQty(_qty.text);
  // المخزون الافتتاحيّ شراءٌ أيضاً: يُسأل من أين دُفع ثمنه.
  bool get _openingOk =>
      _qty.text.trim().isEmpty || (_qtyValue != null && _cost.text.trim().isNotEmpty && _paidFrom != null);
  bool get _ok => !_busy && _name.text.trim().length >= 2 && _priceValue > 0 && (!_isNew || _openingOk);

  Future<void> _submit() async {
    setState(() => _busy = true);
    final name = _name.text.trim();
    final ({bool ok, String? message}) r;
    final it = widget.item;
    if (it == null) {
      r = await SalesApi.createItem(
        name: name,
        salePrice: _priceValue,
        unit: _unit,
        code: _code.text.trim(),
        note: _note.text.trim(),
        qty: _qtyValue,
        unitCost: _qtyValue == null ? null : _costValue,
        paidFrom: _qtyValue == null ? null : _paidFrom,
        categoryId: widget.cats != null ? _catId : null,
        codeAuto: widget.cats != null && _codeAuto,
        companyKey: widget.companyKey,
      );
    } else {
      final patch = <String, dynamic>{
        if (name != it.name) 'name': name,
        if (_priceValue != it.salePrice.round()) 'sale_price': _priceValue,
        if (_unit != it.unit) 'unit': _unit,
        if (_code.text.trim() != (it.code ?? '')) 'code': _code.text.trim(),
        if (_note.text.trim() != (it.note ?? '')) 'note': _note.text.trim(),
        if (_active != it.active) 'active': _active,
        if (widget.cats != null && _catId != it.categoryId) 'category_id': _catId,
        if (widget.cats != null && _codeAuto && _code.text.trim().isEmpty) 'code_auto': true,
      };
      if (patch.isEmpty) {
        Navigator.of(context).pop(false);
        return;
      }
      r = await SalesApi.updateItem(it.id, patch, companyKey: widget.companyKey);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      showSheetSnack(context, (_isNew ? 'sales.item_added' : 'sales.item_saved').tr(namedArgs: {'name': name}));
      Navigator.of(context).pop(true);
      return;
    }
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
  }

  Future<void> _pickCat() async {
    final cats = widget.cats;
    if (cats == null) return;
    final r = await _pickCategory(
      context,
      title: tl('فرع المادّة'),
      none: SaleCategoryTree.noCategory,
      options: SaleCategoryTree.options(cats.categories),
      current: _catId,
    );
    if (r != null && mounted) setState(() => _catId = r.id);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cats = widget.cats;
    // القارئ والنافذة مفتوحة: الكود يُكتب في خانته (لا تُفتح «نتيجة المسح»)
    return BarcodeScanScope(
      enabled: !_busy,
      onScan: (c) => setState(() {
        _code.text = c;
        _codeAuto = false;
      }),
      child: DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.package300,
        title: _isNew ? 'sales.item_new'.tr() : 'sales.item_edit_n'.tr(namedArgs: {'name': widget.item!.name}),
        subtitle: (_isNew ? 'sales.item_new_sub' : 'sales.item_edit_sub').tr(),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: (_isNew ? 'sales.add_item_btn' : 'sales.save').tr(),
        icon: _isNew ? LucideIcons.plus300 : LucideIcons.check300,
        enabled: _ok,
        busy: _busy,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: '${'sales.f_item_name'.tr()} *',
            child: _SheetText(
              controller: _name,
              icon: LucideIcons.package300,
              hint: 'sales.item_name_hint'.tr(),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: '${'sales.f_sale_price'.tr()} *',
            child: _MoneyField(controller: _price, shorthand: _unit != 'meter', onValue: (v) => setState(() => _priceValue = v)),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'sales.f_unit'.tr(),
            child: Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.sm,
              children: [
                for (final e in kSaleUnits.entries)
                  SheetQuickChip(
                    label: e.value,
                    selected: _unit == e.key,
                    onTap: () => setState(() => _unit = e.key),
                  ),
              ],
            ),
          ),
          if (_isNew) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: 'sales.opening'.tr(),
              footnote: _qty.text.trim().isNotEmpty && _cost.text.trim().isEmpty
                  ? 'sales.cost_required'.tr()
                  : 'sales.cost_hint'.tr(),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: _SheetText(
                      controller: _qty,
                      icon: LucideIcons.hash300,
                      hint: 'sales.f_qty'.tr(),
                      maxLength: 12,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      ltr: true,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    flex: 3,
                    child: _MoneyField(controller: _cost, shorthand: _unit != 'meter', onValue: (v) => setState(() => _costValue = v)),
                  ),
                ],
              ),
            ),
            if (_qtyValue != null) ...[
              const SizedBox(height: Sp.md),
              _PaidFromChoice(
                value: _paidFrom,
                onChanged: (v) => setState(() => _paidFrom = v),
                amount: _cost.text.trim().isEmpty ? null : (_qtyValue! * _costValue).round(),
              ),
            ],
          ],
          if (cats != null) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('الفرع'),
              footnote: cats.categories.isEmpty ? tl('لا أفرع بعد — أضفها من «فرع» فوق القائمة') : null,
              child: _CategoryField(
                fieldKey: const ValueKey('sales-item-cat'),
                text: SaleCategoryTree.label(cats.categories, _catId),
                onTap: cats.categories.isEmpty || _busy ? () {} : _pickCat,
              ),
            ),
          ],
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'sales.f_code'.tr(),
            footnote: cats == null
                ? null
                : _codeAuto && _code.text.trim().isEmpty
                    ? tl('يُولَّد عند الحفظ ({0})', ['\u2066MS-…\u2069'])
                    : tl('باركود المصنع، أو امسحه بالقارئ'),
            child: Row(
              children: [
                Expanded(
                  child: _SheetText(
                    controller: _code,
                    icon: LucideIcons.scanBarcode300,
                    hint: _codeAuto ? 'MS-…' : null,
                    maxLength: 64,
                    ltr: true,
                    onChanged: (_) => setState(() => _codeAuto = false),
                  ),
                ),
                if (CameraScan.available) ...[
                  const SizedBox(width: Sp.sm),
                  CameraScanButton(
                    key: const ValueKey('item-camera-scan'),
                    compact: true,
                    enabled: !_busy,
                    onCode: (c) => setState(() {
                      _code.text = c;
                      _codeAuto = false;
                    }),
                  ),
                ],
                if (cats != null && _code.text.trim().isEmpty) ...[
                  const SizedBox(width: Sp.sm),
                  _AutoCodeToggle(on: _codeAuto, onTap: () => setState(() => _codeAuto = !_codeAuto)),
                ],
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'sales.f_note'.tr(),
            child: _SheetText(controller: _note, icon: LucideIcons.fileText300, maxLength: 200),
          ),
          if (!_isNew) ...[
            const SizedBox(height: Sp.lg),
            // صفٌّ بمفتاح — لا SwitchListTile: ListTile داخل شيتٍ بخلفيّة يُخفي أثر اللمس (تنبيه Flutter).
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('sales.active_label'.tr(), style: AppType.label(color: AppColors.textHi)),
                      Text(
                        'sales.active_hint'.tr(),
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Sp.sm),
                Switch(
                  value: _active,
                  activeThumbColor: AppColors.brand,
                  onChanged: (v) => setState(() => _active = v),
                ),
              ],
            ),
          ],
        ],
      ),
      ),
    );
  }
}

class _StockSheet extends StatefulWidget {
  const _StockSheet({required this.item, required this.companyKey});
  final SaleItem item;

  /// شركة المادّة لحظة فتح الشيت (null = المفتوحة).
  final String? companyKey;

  @override
  State<_StockSheet> createState() => _StockSheetState();
}

/// حركة مخزون (قرار المالك ٢٣ أكتوبر): شراء (مصدر ثمنه إجباريّ) · تالف أو عطلان (الاختيار إجباريّ:
/// التالف خسارةٌ الآن، والعطلان خانةٌ تُحسم لاحقاً) · فرق عدّ (± بلا مال).
class _StockSheetState extends State<_StockSheet> {
  final _qty = TextEditingController();
  late final _cost = TextEditingController(text: AmountShorthand.format(widget.item.costAvg.round()));
  final _note = TextEditingController();

  /// 0 شراء · 1 تالف / عطلان · 2 فرق عدّ.
  int _mode = 0;

  /// `damage` (تالف) أو `defect` (عطلان) — بلا اختيارٍ مسبق.
  String? _outKind;
  bool _down = true;
  late int _costValue = widget.item.costAvg.round();
  String? _paidFrom;
  bool _busy = false;

  /// مرجع الحركة: ضغطتان أو انقطاعٌ بعد الحفظ = حركةٌ واحدة (ولا ثمنٌ مرّتين)؛ يتجدّد بعد كلّ حكمٍ وكلّ تغييرٍ للنوع.
  String _ref = SalesApi.newClientRef();

  @override
  void dispose() {
    _qty.dispose();
    _cost.dispose();
    _note.dispose();
    super.dispose();
  }

  bool get _buy => _mode == 0;
  bool get _out => _mode == 1;
  bool get _count => _mode == 2;

  num? get _q => parseSaleQty(_qty.text);

  /// تغيّر المخزون: الشراء والزيادة موجبان، والتالف/العطلان والنقص سالبان.
  num? get _delta => _q == null ? null : (_buy || (_count && !_down) ? _q! : -_q!);
  num? get _after => _delta == null ? null : widget.item.qty + _delta!;
  num? get _newAvg {
    final q = _q;
    if (!_buy || q == null) return null;
    final it = widget.item;
    return it.qty > 0 ? (it.qty * it.costAvg + q * _costValue) / (it.qty + q) : _costValue;
  }

  num? get _amount => !_buy || _q == null || _cost.text.trim().isEmpty ? null : (_q! * _costValue).round();

  /// التالف/العطلان بالكلفة المتوسّطة الآن (الخادم يحسبها لحظة الحفظ).
  num? get _outValue => _out && _q != null ? widget.item.costAvg * _q! : null;
  String? get _kind => _buy ? 'purchase' : (_count ? 'adjust' : _outKind);

  bool get _ok =>
      !_busy &&
      _q != null &&
      _kind != null &&
      (_after ?? -1) >= 0 &&
      (_buy ? _cost.text.trim().isNotEmpty && _paidFrom != null : _note.text.trim().length >= 2);

  void _setOut(String k) => setState(() {
        _outKind = k;
        _ref = SalesApi.newClientRef();
      });

  Future<void> _submit() async {
    final kind = _kind;
    final q = _q;
    if (kind == null || q == null) return;
    setState(() => _busy = true);
    final r = await SalesApi.stock(
      widget.item.id,
      kind: kind,
      qty: _count ? _delta! : q,
      unitCost: _buy ? _costValue : null,
      note: _note.text.trim(),
      paidFrom: _buy ? _paidFrom : null,
      clientRef: _ref,
      companyKey: widget.companyKey,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final it = widget.item;
      final qty = saleQtyText(q, it.unit);
      final loss = r.loss ?? 0;
      showSheetSnack(
        context,
        switch (kind) {
          'adjust' => 'sales.adjusted'.tr(namedArgs: {'name': it.name, 'qty': saleQtyText(_after!, it.unit)}),
          'damage' => loss > 0
              ? 'sales.damaged_loss'.tr(namedArgs: {'name': it.name, 'qty': qty, 'amount': _money(loss)})
              : 'sales.damaged'.tr(namedArgs: {'name': it.name, 'qty': qty}),
          'defect' => 'sales.defected'.tr(namedArgs: {'name': it.name, 'qty': qty}),
          _ => _paidFrom == 'box' && (_amount ?? 0) > 0
              ? 'sales.purchased_box'.tr(namedArgs: {'name': it.name, 'qty': qty, 'amount': _money(_amount!)})
              : 'sales.purchased'.tr(namedArgs: {'name': it.name, 'qty': qty}),
        },
      );
      Navigator.of(context).pop(true);
      return;
    }
    if (!r.ambiguous && r.code != 'IN_PROGRESS') setState(() => _ref = SalesApi.newClientRef());
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final it = widget.item;
    final q = _q;
    final after = _after;
    final avg = _newAvg;
    final outValue = _outValue;
    final noteLabel = _buy
        ? 'sales.f_supplier_note'.tr()
        : '${(_count ? 'sales.f_reason' : _outKind == 'defect' ? 'sales.f_defect' : 'sales.f_damage_reason').tr()} *';
    return DesignSheet(
      header: SheetHeaderBar(
        icon: _buy ? LucideIcons.packagePlus300 : (_out ? LucideIcons.packageX300 : LucideIcons.clipboardCheck300),
        title: it.name,
        subtitle: [
          'sales.stock_sub'.tr(namedArgs: {'qty': saleQtyText(it.qty, it.unit), 'amount': _money(it.costAvg)}),
          if (it.hasDefective) 'sales.defective_chip_n'.tr(namedArgs: {'qty': saleQtyText(it.qtyDefective, it.unit)}),
        ].join(' · '),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: (_buy
                ? 'sales.purchase_btn'
                : _count
                    ? 'sales.count_btn'
                    : switch (_outKind) {
                        'damage' => 'sales.damage_btn',
                        'defect' => 'sales.defect_btn',
                        _ => 'sales.out_pick_btn',
                      })
            .tr(),
        icon: LucideIcons.check300,
        enabled: _ok,
        busy: _busy,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSegmented(
            labels: ['sales.mode_purchase'.tr(), 'sales.mode_out'.tr(), 'sales.mode_count'.tr()],
            selectedIndex: _mode,
            onSelect: (i) => setState(() {
              _mode = i;
              _ref = SalesApi.newClientRef();
            }),
          ),
          if (_out) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: '${'sales.out_q'.tr()} *',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ChoiceCard(
                    selected: _outKind == 'damage',
                    icon: LucideIcons.packageX300,
                    title: 'sales.damage_title'.tr(),
                    subtitle: 'sales.damage_sub'.tr(),
                    onTap: () => _setOut('damage'),
                  ),
                  const SizedBox(height: Sp.sm),
                  _ChoiceCard(
                    selected: _outKind == 'defect',
                    icon: LucideIcons.wrench300,
                    title: 'sales.defect_title'.tr(),
                    subtitle: 'sales.defect_sub'.tr(),
                    onTap: () => _setOut('defect'),
                  ),
                ],
              ),
            ),
          ],
          if (_count) ...[
            const SizedBox(height: Sp.sm),
            SheetSegmented(
              labels: ['sales.dir_down'.tr(), 'sales.dir_up'.tr()],
              selectedIndex: _down ? 0 : 1,
              onSelect: (i) => setState(() {
                _down = i == 0;
                _ref = SalesApi.newClientRef();
              }),
            ),
          ],
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: '${'sales.f_qty'.tr()} (${saleUnitLabel(it.unit)}) *',
            child: _SheetText(
              controller: _qty,
              icon: LucideIcons.hash300,
              maxLength: 12,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ltr: true,
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (_buy) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: '${'sales.f_unit_cost'.tr()} *',
              child: _MoneyField(controller: _cost, shorthand: widget.item.unit != 'meter', onValue: (v) => setState(() => _costValue = v)),
            ),
            const SizedBox(height: Sp.lg),
            _PaidFromChoice(value: _paidFrom, onChanged: (v) => setState(() => _paidFrom = v), amount: _amount),
          ],
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: noteLabel,
            child: _SheetText(
              controller: _note,
              icon: LucideIcons.fileText300,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (after != null) ...[
            const SizedBox(height: Sp.lg),
            SheetSummaryBox(
              label: 'sales.qty_after'.tr(),
              value: saleQtyText(after, it.unit),
              valueColor: after < 0 ? AppColors.error : null,
            ),
            if (avg != null) ...[
              const SizedBox(height: Sp.sm),
              SheetSummaryBox(label: 'sales.avg_after'.tr(), value: _money(avg)),
            ],
            if (after >= 0 && outValue != null && _outKind == 'damage') ...[
              const SizedBox(height: Sp.sm),
              SheetSummaryBox(label: 'sales.loss_preview'.tr(), value: _money(outValue), valueColor: AppColors.error),
            ],
            if (after >= 0 && outValue != null && q != null && _outKind == 'defect') ...[
              const SizedBox(height: Sp.sm),
              SheetSummaryBox(
                label: 'sales.defective_after'.tr(),
                value: '${saleQtyText(it.qtyDefective + q, it.unit)} · ${_money(it.defectiveValue + outValue)}',
              ),
            ],
            if (after < 0)
              Padding(
                padding: const EdgeInsets.only(top: Sp.xs),
                child: Text(
                  _out ? 'sales.out_over_n'.tr(namedArgs: {'qty': saleQtyText(it.qty, it.unit)}) : 'sales.below_zero'.tr(),
                  style: AppType.muted(color: AppColors.error).copyWith(fontSize: 11.5),
                ),
              ),
          ],
          const SizedBox(height: Sp.md),
          Text(
            (_buy ? 'sales.purchase_info' : (_out ? 'sales.out_info' : 'sales.count_info')).tr(),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// أين دخل ما رجّعه المورّد — إجباريّ حين يرجّع مبلغاً: الصندوق يزيد صندوق التسوية بالمبلغ، وخارجه لا.
class _RefundToChoice extends StatelessWidget {
  const _RefundToChoice({required this.value, required this.onChanged, required this.amount});
  final String? value;
  final ValueChanged<String> onChanged;
  final num amount;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SheetSection(
      label: '${'sales.refund_to'.tr()} *',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ChoiceCard(
            selected: value == 'box',
            icon: LucideIcons.wallet300,
            title: 'sales.refund_box'.tr(),
            subtitle: 'sales.refund_box_sub_n'.tr(namedArgs: {'amount': _money(amount)}),
            onTap: () => onChanged('box'),
          ),
          const SizedBox(height: Sp.sm),
          _ChoiceCard(
            selected: value == 'outside',
            icon: LucideIcons.boxes300,
            title: 'sales.refund_outside'.tr(),
            subtitle: 'sales.refund_outside_sub'.tr(),
            onTap: () => onChanged('outside'),
          ),
        ],
      ),
    );
  }
}

class _DefectSheet extends StatefulWidget {
  const _DefectSheet({required this.item, required this.companyKey});
  final SaleItem item;

  /// شركة المادّة لحظة فتح الشيت (null = المفتوحة).
  final String? companyKey;

  @override
  State<_DefectSheet> createState() => _DefectSheetState();
}

/// حسم خانة «العطلان» (قرار المالك ٢٣ أكتوبر): تصلّحت ⇒ للمخزون بكلفتها · ما تتصلّح ⇒ قيمتها خسارة ·
/// رجّعتها للمورّد ⇒ الخسارة قيمتها ناقص ما رجّعه (ومبلغه للصندوق أو خارجه). القيمة تقديرٌ بنسبة الكمّيّة —
/// الخادم يحسم.
class _DefectSheetState extends State<_DefectSheet> {
  late final _qtyCtl = TextEditingController(text: _qty3(widget.item.qtyDefective));
  final _refund = TextEditingController();
  final _note = TextEditingController();

  /// `repair` · `defect_writeoff` · `supplier_return` — بلا اختيارٍ مسبق.
  String? _action;
  int _refundValue = 0;
  String? _refundTo;
  bool _busy = false;
  String _ref = SalesApi.newClientRef();

  @override
  void dispose() {
    _qtyCtl.dispose();
    _refund.dispose();
    _note.dispose();
    super.dispose();
  }

  static String _qty3(num q) => q > 0 ? _qty(q) : '';

  num? get _q => parseSaleQty(_qtyCtl.text);
  bool get _over => (_q ?? 0) > widget.item.qtyDefective + 1e-9;
  num? get _value => _q == null || _over ? null : widget.item.defectiveValueOf(_q!);
  num? get _loss {
    final v = _value;
    if (v == null) return null;
    return switch (_action) {
      'defect_writeoff' => v,
      'supplier_return' => ((v - _refundValue) * 100).round() / 100,
      _ => null,
    };
  }

  num? get _after => _action == 'repair' && _q != null && !_over ? widget.item.qty + _q! : null;
  num? get _newAvg {
    final q = _q;
    final v = _value;
    if (_action != 'repair' || q == null || v == null) return null;
    final it = widget.item;
    return it.qty > 0 ? (it.qty * it.costAvg + v) / (it.qty + q) : v / q;
  }

  bool get _ok =>
      !_busy &&
      _action != null &&
      _q != null &&
      !_over &&
      (_action != 'defect_writeoff' || _note.text.trim().length >= 2) &&
      (_action != 'supplier_return' || _refundValue == 0 || _refundTo != null);

  void _pick(String a) => setState(() {
        _action = a;
        _ref = SalesApi.newClientRef();
      });

  Future<void> _submit() async {
    final a = _action;
    final q = _q;
    if (a == null || q == null) return;
    setState(() => _busy = true);
    final r = await SalesApi.stock(
      widget.item.id,
      kind: a,
      qty: q,
      note: _note.text.trim(),
      refund: a == 'supplier_return' ? _refundValue : null,
      refundTo: a == 'supplier_return' && _refundValue > 0 ? _refundTo : null,
      clientRef: _ref,
      companyKey: widget.companyKey,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final it = widget.item;
      final args = {'name': it.name, 'qty': saleQtyText(q, it.unit)};
      final l = r.loss ?? 0;
      showSheetSnack(
        context,
        [
          switch (a) {
            'repair' => 'sales.repaired'.tr(namedArgs: args),
            'defect_writeoff' => 'sales.written_off'.tr(namedArgs: args),
            _ => 'sales.returned'.tr(namedArgs: args),
          },
          if (a == 'supplier_return' && _refundValue > 0)
            (_refundTo == 'box' ? 'sales.returned_box_n' : 'sales.returned_out_n')
                .tr(namedArgs: {'amount': _money(_refundValue)}),
          if (l > 0) 'sales.mv_loss_n'.tr(namedArgs: {'amount': _money(l)}),
          if (l < 0) 'sales.mv_gain_n'.tr(namedArgs: {'amount': _money(-l)}),
        ].join(' · '),
      );
      Navigator.of(context).pop(true);
      return;
    }
    if (!r.ambiguous && r.code != 'IN_PROGRESS') setState(() => _ref = SalesApi.newClientRef());
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final it = widget.item;
    final a = _action;
    final value = _value;
    final loss = _loss;
    final after = _after;
    final avg = _newAvg;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.wrench300,
        title: 'sales.defect_sheet_title_n'.tr(namedArgs: {'name': it.name}),
        subtitle: 'sales.defect_sheet_sub'.tr(
          namedArgs: {'qty': saleQtyText(it.qtyDefective, it.unit), 'amount': _money(it.defectiveValue)},
        ),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: switch (a) {
          'repair' => 'sales.repair_btn',
          'defect_writeoff' => 'sales.writeoff_btn',
          'supplier_return' => 'sales.return_btn',
          _ => 'sales.defect_pick_btn',
        }
            .tr(),
        icon: LucideIcons.check300,
        enabled: _ok,
        busy: _busy,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: '${'sales.out_q'.tr()} *',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ChoiceCard(
                  selected: a == 'repair',
                  icon: LucideIcons.wrench300,
                  title: 'sales.repair_title'.tr(),
                  subtitle: 'sales.repair_sub'.tr(),
                  onTap: () => _pick('repair'),
                ),
                const SizedBox(height: Sp.sm),
                _ChoiceCard(
                  selected: a == 'defect_writeoff',
                  icon: LucideIcons.trash2300,
                  title: 'sales.writeoff_title'.tr(),
                  subtitle: 'sales.writeoff_sub'.tr(),
                  onTap: () => _pick('defect_writeoff'),
                ),
                const SizedBox(height: Sp.sm),
                _ChoiceCard(
                  selected: a == 'supplier_return',
                  icon: LucideIcons.truck300,
                  title: 'sales.return_title'.tr(),
                  subtitle: 'sales.return_sub'.tr(),
                  onTap: () => _pick('supplier_return'),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: '${'sales.f_qty'.tr()} (${saleUnitLabel(it.unit)}) *',
            child: _SheetText(
              controller: _qtyCtl,
              icon: LucideIcons.hash300,
              maxLength: 12,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ltr: true,
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (a == 'supplier_return') ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: 'sales.f_refund'.tr(),
              child: _MoneyField(controller: _refund, onValue: (v) => setState(() => _refundValue = v)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text('sales.f_refund_hint'.tr(), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5)),
            ),
            if (_refundValue > 0) ...[
              const SizedBox(height: Sp.lg),
              _RefundToChoice(value: _refundTo, onChanged: (v) => setState(() => _refundTo = v), amount: _refundValue),
            ],
          ],
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: a == 'defect_writeoff' ? '${'sales.f_reason'.tr()} *' : 'sales.f_note_opt'.tr(),
            child: _SheetText(
              controller: _note,
              icon: LucideIcons.fileText300,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (_over)
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Text(
                'sales.defective_over_n'.tr(namedArgs: {'qty': saleQtyText(it.qtyDefective, it.unit)}),
                style: AppType.muted(color: AppColors.error).copyWith(fontSize: 11.5),
              ),
            )
          else if (a != null && value != null) ...[
            const SizedBox(height: Sp.lg),
            SheetSummaryBox(label: 'sales.value_at_cost'.tr(), value: _money(value)),
            if (after != null) ...[
              const SizedBox(height: Sp.sm),
              SheetSummaryBox(label: 'sales.qty_stock_after'.tr(), value: saleQtyText(after, it.unit)),
            ],
            if (avg != null) ...[
              const SizedBox(height: Sp.sm),
              SheetSummaryBox(label: 'sales.avg_after'.tr(), value: _money(avg)),
            ],
            if (loss != null) ...[
              const SizedBox(height: Sp.sm),
              SheetSummaryBox(
                label: (loss >= 0 ? 'sales.loss' : 'sales.gain').tr(),
                value: _money(loss.abs()),
                valueColor: loss > 0 ? AppColors.error : AppColors.success,
              ),
            ],
          ],
          const SizedBox(height: Sp.md),
          Text(
            'sales.defect_info'.tr(),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.6),
          ),
        ],
      ),
    );
  }
}

class _MovesSheet extends StatefulWidget {
  const _MovesSheet({required this.item, this.canItems = false, this.onChanged, required this.companyKey});
  final SaleItem item;

  /// شركة المادّة لحظة فتح الشيت (null = المفتوحة).
  final String? companyKey;

  /// إلغاء الحركة اليدويّة الخاطئة بصلاحيّة الموادّ (والقسم مفعّل).
  final bool canItems;

  /// بعد إلغاء حركة: تُحدَّث الموادّ خلف الشيت فوراً (مهما أُغلق بعدها).
  final Future<void> Function()? onChanged;

  @override
  State<_MovesSheet> createState() => _MovesSheetState();
}

class _MovesSheetState extends State<_MovesSheet> {
  List<StockMove>? _rows;
  String? _error;

  /// إلغاء حركةٍ يدويّة خاطئة (شراء، فرق عدّ، تالف، عطلان، تصليح، شطب، إرجاعٌ للمورّد) — آخر حركةٍ على
  /// المادّة وحدها: يرجع كلّ شيءٍ كما كان، والخسارة تُلغى، والنقد بعكسه.
  StockMove? _voiding;
  final _reason = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _load() {
    SalesApi.moves(widget.item.id, companyKey: widget.companyKey).then((r) {
      if (!mounted) return;
      setState(() {
        _rows = r.rows;
        _error = r.error;
      });
    });
  }

  Future<void> _submitVoid() async {
    final m = _voiding;
    if (m == null) return;
    setState(() => _busy = true);
    final r = await SalesApi.voidMove(widget.item.id, m.id, _reason.text.trim(), companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      showSheetSnack(
        context,
        m.kind == 'purchase'
            ? (r.refund > 0
                ? 'sales.purchase_voided_box'.tr(namedArgs: {'amount': _money(r.refund)})
                : 'sales.purchase_voided'.tr())
            : [
                'sales.move_voided'.tr(namedArgs: {'kind': _kind(m.kind)}),
                if ((m.loss ?? 0) != 0) 'sales.move_voided_loss'.tr(),
                if (r.boxDelta > 0) 'sales.move_voided_box_in_n'.tr(namedArgs: {'amount': _money(r.boxDelta)}),
                if (r.boxDelta < 0) 'sales.move_voided_box_out_n'.tr(namedArgs: {'amount': _money(-r.boxDelta)}),
              ].join(' · '),
      );
      setState(() {
        _voiding = null;
        _reason.clear();
        _rows = null;
      });
      _load();
      widget.onChanged?.call();
      return;
    }
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
    _load();
  }

  static String _kind(String k) => switch (k) {
        'purchase' => 'sales.mv_purchase'.tr(),
        'sale' => 'sales.mv_sale'.tr(),
        'return' => 'sales.mv_return'.tr(),
        'purchase_void' => 'sales.mv_purchase_void'.tr(),
        'damage' => 'sales.mv_damage'.tr(),
        'defect' => 'sales.mv_defect'.tr(),
        'repair' => 'sales.mv_repair'.tr(),
        'defect_writeoff' => 'sales.mv_defect_writeoff'.tr(),
        'supplier_return' => 'sales.mv_supplier_return'.tr(),
        'void' => 'sales.mv_void'.tr(),
        _ => 'sales.mv_adjust'.tr(),
      };

  /// أثر الحركة بالمال: خسارتها (موجبة) أو ربحها، وسطر الإلغاء يُلغيهما — الموجب سيّئٌ دائماً.
  static String? _lossText(StockMove m) {
    final l = m.loss ?? 0;
    if (l == 0) return null;
    final amount = {'amount': _money(l.abs())};
    if (m.kind == 'void') return (l < 0 ? 'sales.mv_loss_undone_n' : 'sales.mv_gain_undone_n').tr(namedArgs: amount);
    return (l > 0 ? 'sales.mv_loss_n' : 'sales.mv_gain_n').tr(namedArgs: amount);
  }

  /// ما يرجع بالضبط عند إلغاء الحركة.
  static String _voidInfo(StockMove v) {
    final q = _qty(v.qty.abs());
    if (v.kind == 'purchase') {
      return v.paidFrom == 'box' && v.unitCost != null
          ? 'sales.purchase_void_info_box'.tr(namedArgs: {'qty': q, 'amount': _money((v.qty * v.unitCost!).round())})
          : 'sales.purchase_void_info'.tr(namedArgs: {'qty': q});
    }
    final base = switch (v.kind) {
      'adjust' => 'sales.void_info_adjust'.tr(namedArgs: {'qty': '${v.qty > 0 ? '+' : '−'}$q'}),
      'damage' => 'sales.void_info_damage'.tr(namedArgs: {'qty': q}),
      'defect' => 'sales.void_info_defect'.tr(namedArgs: {'qty': q}),
      'repair' => 'sales.void_info_repair'.tr(namedArgs: {'qty': q}),
      'defect_writeoff' => 'sales.void_info_writeoff'.tr(namedArgs: {'qty': q}),
      'supplier_return' => 'sales.void_info_return'.tr(namedArgs: {'qty': q}),
      _ => 'sales.void_info_other'.tr(namedArgs: {'kind': _kind(v.kind)}),
    };
    return '${[
      base,
      if ((v.loss ?? 0) != 0) 'sales.void_info_loss_n'.tr(namedArgs: {'amount': _money(v.loss!.abs())}),
      if (v.kind == 'supplier_return' && v.paidFrom == 'box' && (v.refund ?? 0) > 0)
        'sales.void_info_box_n'.tr(namedArgs: {'amount': _money(v.refund!)}),
    ].join('sales.void_info_sep'.tr())}.';
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final it = widget.item;
    final rows = _rows;
    final v = _voiding;
    return PopScope(
      canPop: !_busy,
      child: DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.history300,
          title: 'sales.moves_title_n'.tr(namedArgs: {'name': it.name}),
          subtitle: [
            'sales.available_n'.tr(namedArgs: {'qty': saleQtyText(it.qty, it.unit)}),
            if (it.hasDefective) 'sales.defective_chip_n'.tr(namedArgs: {'qty': saleQtyText(it.qtyDefective, it.unit)}),
          ].join(' · '),
          onClose: () => Navigator.of(context).pop(),
        ),
        footer: v == null
            ? null
            : SheetFooterBar(
                label: (v.kind == 'purchase' ? 'sales.purchase_void_btn' : 'sales.move_void_btn').tr(),
                icon: LucideIcons.undo2300,
                color: AppColors.error,
                enabled: _reason.text.trim().length >= 2 && !_busy,
                busy: _busy,
                onPressed: _submitVoid,
                above: Padding(
                  padding: const EdgeInsets.only(bottom: Sp.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _voidInfo(v),
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.6),
                      ),
                      const SizedBox(height: Sp.sm),
                      _SheetText(
                        controller: _reason,
                        icon: LucideIcons.fileText300,
                        hint: (v.kind == 'purchase' ? 'sales.purchase_void_hint' : 'sales.move_void_hint').tr(),
                        maxLength: 200,
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: Sp.xs),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _voiding = null;
                                    _reason.clear();
                                  }),
                          child: Text('sales.purchase_void_cancel'.tr()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        body: rows == null
            ? (_error != null
                ? _Notice(icon: LucideIcons.history300, text: _error!)
                : const Padding(
                    padding: EdgeInsets.symmetric(vertical: Sp.huge),
                    child: Center(child: CircularProgressIndicator()),
                  ))
            : rows.isEmpty
                ? _Notice(icon: LucideIcons.history300, text: 'sales.no_moves'.tr())
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final m in rows)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: Sp.x6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: Sp.x6,
                                      runSpacing: Sp.xxs,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          m.saleId == null ? _kind(m.kind) : '${_kind(m.kind)} #${m.saleId}',
                                          style: AppType.label(color: m.voided ? AppColors.textLow : AppColors.textHi)
                                              .copyWith(fontSize: 13.5, decoration: m.voided ? TextDecoration.lineThrough : null),
                                        ),
                                        if (m.kind == 'purchase' && m.paidFrom != null)
                                          _Chip(
                                            (m.paidFrom == 'box' ? 'sales.paid_box' : 'sales.paid_outside').tr(),
                                            m.paidFrom == 'box' ? AppTone.warning : AppTone.neutral,
                                          ),
                                        if (m.voided) _Chip('sales.st_void'.tr(), AppTone.neutral),
                                        // «المخزن المشترك»: حركة صفحةٍ أخرى — نقدها بصندوقها، وتُلغى من صفحتها وحدها
                                        if (m.otherPage) _Chip(tl('من صفحةٍ أخرى'), AppTone.info),
                                      ],
                                    ),
                                    Text(
                                      [
                                        if ((m.kind == 'purchase' || m.kind == 'purchase_void') && m.unitCost != null)
                                          'sales.mv_cost_n'.tr(namedArgs: {'amount': _money(m.unitCost!)}),
                                        if (m.note != null) m.note!,
                                        m.employeeId == null ? 'sales.manager'.tr() : (m.by ?? 'settle.employee'.tr()),
                                        iso(_time(m.at)),
                                      ].join(' · '),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                                    ),
                                    // أثر الحركة: الخسارة أو إلغاؤها، وما رجّعه المورّد وأين دخل، والعطلان بعدها.
                                    if (_lossText(m) != null || (m.refund ?? 0) != 0 || (m.defectiveAfter != null && !m.defectiveOnly))
                                      Wrap(
                                        spacing: Sp.sm,
                                        children: [
                                          if (_lossText(m) != null)
                                            Text(
                                              _lossText(m)!,
                                              style: AppType.muted(color: (m.loss ?? 0) > 0 ? AppColors.error : AppColors.success)
                                                  .copyWith(fontSize: 11.5),
                                            ),
                                          if ((m.refund ?? 0) != 0)
                                            Text(
                                              [
                                                ((m.refund ?? 0) > 0 ? 'sales.mv_refund_n' : 'sales.mv_refund_undone_n')
                                                    .tr(namedArgs: {'amount': _money(m.refund!.abs())}),
                                                if (m.paidFrom == 'box') 'sales.refund_box'.tr(),
                                                if (m.paidFrom == 'outside') 'sales.refund_outside'.tr(),
                                              ].join(' · '),
                                              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                                            ),
                                          if (m.defectiveAfter != null && !m.defectiveOnly)
                                            Text(
                                              'sales.mv_def_after_n'.tr(namedArgs: {'qty': _qty(m.defectiveAfter!)}),
                                              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                                            ),
                                        ],
                                      ),
                                    if (m.voidable && widget.canItems && v == null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: Sp.xxs),
                                        child: TextButton.icon(
                                          onPressed: () => setState(() => _voiding = m),
                                          icon: Icon(LucideIcons.undo2300, size: 14, color: AppColors.error),
                                          label: Text(
                                            (m.kind == 'purchase' ? 'sales.purchase_void_btn' : 'sales.move_void_btn').tr(),
                                            style: AppType.label(color: AppColors.error).copyWith(fontSize: 12.5),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: Sp.sm),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${m.qty > 0 ? '+' : '-'}${_qty(m.qty.abs())}',
                                    textDirection: TextDirection.ltr,
                                    style: AppType.label(color: m.qty < 0 ? AppColors.error : AppColors.success)
                                        .copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                                  ),
                                  // حركةٌ على خانة العطلان وحدها: المخزون لم يتغيّر ⇒ العمود يعرض العطلان بعدها.
                                  Text(
                                    m.defectiveOnly
                                        ? 'sales.def_after_short_n'.tr(namedArgs: {'qty': _qty(m.defectiveAfter!)})
                                        : '← ${_qty(m.qtyAfter)}',
                                    style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
      ),
    );
  }
}
