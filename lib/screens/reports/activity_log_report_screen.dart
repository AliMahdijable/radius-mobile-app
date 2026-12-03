import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/util/server_time.dart';
import '../../api/company_route.dart';
import '../../api/expenses_api.dart';
import '../../api/reports_api.dart';
import '../../core/util/format.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_report_loader.dart';
import '../../widgets/company_tag.dart';
import '../../widgets/merged_company_strip.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'widgets/action_labels.dart';
import 'widgets/date_range_chip.dart';
import 'widgets/report_export.dart';
import 'widgets/report_filters.dart';
import 'widgets/report_log_tile.dart';
import 'widgets/report_pagination.dart';
import 'widgets/report_permission_gate.dart';
import 'widgets/scope_helper.dart';
import '../desktop/desk_widgets.dart';
import '../../services/merged_text.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// سجل النشاط الكامل — كل العمليات في النظام، مع filter فترة + بحث +
/// pagination + تصدير.
class ActivityLogReportScreen extends StatefulWidget {
  const ActivityLogReportScreen({super.key});

  @override
  State<ActivityLogReportScreen> createState() =>
      _ActivityLogReportScreenState();
}

class _ActivityLogReportScreenState extends State<ActivityLogReportScreen> {
  DateRange _range = DateRange.thisWeek();
  String _search = '';
  List<ActivityRow> _rows = const [];
  bool _loading = true;
  String? _error;
  final _searchCtrl = TextEditingController();
  List<String>? _scopeIds;
  int _visibleCount = kReportPageStep;

  /// فلاتر متقدّمة (مدير الحركة / مدير المستخدم / الموظف).
  ReportFilters _filters = const ReportFilters();

  // مطلب المستخدم 2026-07-12: نستثني الإشعارات الآليّة من كل التقارير
  // (EXPIRY_NOTIFICATION، AUTO_NOTIFICATION، NEAR_EXPIRY_NOTIFICATION). ما
  // تخص المدير كحركة يدوية — نبقيها في inbox فقط.
  static const _excludedTypes = {
    'EXPIRY_NOTIFICATION',
    'NEAR_EXPIRY_NOTIFICATION',
    'AUTO_NOTIFICATION',
  };

  // ── «كل الشركات» (٧ نوفمبر — المالك: «التقارير… بنفس فكرة عرض المشتركين والاختيار بين الكل وشركة»): الشاشة نفسها وشريط
  // الشركات أعلاها، والحركات معاً الأحدث أوّلاً بشارة شركتها. حركات كلّ شركةٍ بطلبٍ موجَّه بنطاقها هي (معرّف مديرها)، والمتعذّرة
  // تُسمّى، وشركةٌ بلغت سقف الحركات «قد تنقص». الصرفيات من قائمةٍ لا يوجّهها الخادم لغير الشركة المفتوحة ⇒ لا تُخلط هنا (سطرٌ
  // في الشريط يقول ذلك). فلاتر المدير والموظّف لقوائم المفتوحة فتُخفى، ونوع الحركة يبقى.
  bool get _mergedOn => MergedMode.active.value;
  MergedReport<ActivityRow>? _merged;
  int _gen = 0;
  static const _rowCap = 5000;

  /// الصفوف قبل فلتر النوع — كلٌّ بمفتاح شركته في الوضع (الأحدث أوّلاً بين الشركات).
  List<({String? key, ActivityRow row})> get _base {
    final m = _mergedOn ? _merged : null;
    if (m == null) return [for (final r in _rows) (key: null, row: r)];
    final rows = [for (final e in m.rowsFor(MergedMode.focused?.key)) (key: e.key as String?, row: e.row)];
    rows.sort((a, b) => b.row.createdAt.compareTo(a.row.createdAt));
    return rows;
  }

  void _onMergedMode() {
    if (!mounted) return;
    _merged = null;
    _filters = ReportFilters(actionTypes: _filters.actionTypes);
    _load();
  }

  void _onMergedFocus() {
    if (mounted && _mergedOn) setState(() => _visibleCount = kReportPageStep);
  }

  String? _mergedNote(MergedReport<ActivityRow> m) {
    final focus = MergedMode.focused;
    final lines = <String>[
      if (m.noteFor(focus?.key,
              unsupportedText: tl('لا حركاتٍ تُقرأ لنوعها من هنا'),
              missingText: 'merged.missing'.trm(args: [m.missing.map((c) => c.name).join(tl('، '))]))
          case final n?)
        n,
      mergedWord(tl('المصاريف لا تُخلط هنا — تظهر في سجلّ كلّ شركةٍ حين تفتحها وحدها'),
          tl('المصاريف لا تُخلط هنا — تظهر في سجلّ كلّ صفحةٍ حين تفتحها وحدها')),
    ];
    return lines.join('\n');
  }

  // فلتر النوع القديم استُبدل بـReportFiltersPanel multi-select.
  List<({String? key, ActivityRow row})> get _visibleRows {
    final base = _base.where(
        (e) => !_excludedTypes.contains(e.row.actionType.toUpperCase().trim()));
    final types = _filters.actionTypes;
    if (types == null || types.isEmpty) return base.toList();
    final wanted = types.toSet();
    return base
        .where((e) => wanted.contains(e.row.actionType.toUpperCase().trim()))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    MergedMode.active.addListener(_onMergedMode);
    MergedMode.focus.addListener(_onMergedFocus);
    _load();
  }

  @override
  void dispose() {
    _gen++;
    MergedMode.active.removeListener(_onMergedMode);
    MergedMode.focus.removeListener(_onMergedFocus);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    if (_mergedOn) {
      // كلّ شركةٍ بنطاقها هي (معرّف مديرها) — نطاق المفتوحة لا يُرسل لغيرها
      final m = await loadMergedReport<ActivityRow>(
        perms: const ['reports.activity_log'],
        supports: (c) => c.provider != MergedProvider.ftth && c.provider != MergedProvider.fiberx,
        fetch: (c) async {
          final r = await ReportsApi.activities(
            from: _range.from,
            to: _range.to,
            search: _search.isEmpty ? null : _search,
            userIds: [c.adminId],
            limit: _rowCap,
          );
          return (
            ok: r.ok,
            rows: r.rows,
            error: r.error,
            note: r.ok && r.rows.length >= _rowCap ? tl('بلغت {0} حركة — قد تنقص', [formatIQD(_rowCap)]) : null,
          );
        },
      );
      if (!mounted || gen != _gen || !_mergedOn) return;
      setState(() {
        _loading = false;
        _merged = m;
        _rows = const [];
        _error = m.parts.any((p) => p.ok) ? null : 'common.load_failed'.tr();
        _visibleCount = kReportPageStep;
      });
      return;
    }
    _scopeIds ??= await loadScopeUserIds();
    // نجلب activities + expenses بالتوازي.
    // الصرفيات في جدول منفصل ولا تظهر في /api/activities — نجلبها من
    // /api/admin/expenses ونحوّلها إلى ActivityRow صناعية.
    //
    // ⚠️ **لا Future.wait ولا تحويل سجلٍّ بشكله.** سجلّات Dart تُطابَق **بنيويّاً**، و`Future.wait` يُسقط النوعين إلى Object فلا
    // يرى `flutter analyze` شيئاً: كان هنا `results[1] as ({rows, total, archive})` — فلمّا أضاف ٨ نوفمبر (abd6a2a2) حقل
    // `routedWrites` إلى `ExpensesApi.list` رمى التحويل **وقت التشغيل** وعلقت الشاشة على التحميل أبداً في 179–182 (المالك ١٥ نوفمبر:
    // «سجل النشاط لحد هسه ع حاله» — والخادم يردّ خلال ربع ثانية). وقبله كُسر بالطريقة نفسها حين أُضيف `archive`. الآن `(a, b).wait`:
    // الطلبان معاً كما كانا، وكلٌّ بنوعه من دالّته — حقلٌ جديد لا يكسر شيئاً. test/activity_log_loads_test.dart يحرسه.
    final ({bool ok, List<ActivityRow> rows, String? error}) r;
    final List<ExpenseRow> expenses;
    try {
      final (acts, exps) = await (
        ReportsApi.activities(
          from: _range.from,
          to: _range.to,
          search: _search.isEmpty ? null : _search,
          userIds: _filters.actionManagerId == null ? _scopeIds : null,
          actionManagerId: _filters.actionManagerId,
          userManager: _filters.userManager,
          employeeId: _filters.employeeId,
          limit: 5000,
        ),
        // ⚠️ **السجلّ يعرض كلّ شيء — ومعه المسوّى.**
        //
        // الخادم يُخفي ما غطّته تسويةٌ فعّالة افتراضيّاً، وهو الصواب في
        // شاشات «الآن». أمّا هنا فسجلّ تدقيق: بدون هذه الراية تختفي
        // الصرفيات المسوّاة بينما تبقى التفعيلات، فيبدو السجلّ ناقصاً
        // بلا سبب. (`docs/settlements-prompt.md` §٦-٦)
        // صرفيات الشركة المفتوحة صراحةً (لا لقسم «الصرفيات» ظاهرٍ لشركةٍ أخرى ببادئته)
        CompanyRoute.runOpen(() => ExpensesApi.list(
              from: _fmt(_range.from),
              to: _fmt(_range.to),
              limit: 2000,
              includeArchived: true,
            )),
      ).wait;
      r = acts;
      expenses = exps.rows;
    } catch (e) {
      // شبكة أمان: أيّ رميةٍ هنا تُنهي التحميل برسالة «تعذّر» لا بمؤشّرٍ لا ينتهي (الدالّتان تلتقطان أخطاءهما أصلاً).
      if (kDebugMode) debugPrint('🔴 activity-log load: $e');
      if (!mounted || gen != _gen || _mergedOn) return;
      setState(() {
        _merged = null;
        _loading = false;
        _rows = const [];
        _error = 'common.load_failed'.tr();
      });
      return;
    }

    if (!mounted || gen != _gen || _mergedOn) return;

    // نحوّل الصرفيات لـActivityRow-shaped rows. نصنع id مركّب مع فارق
    // كبير حتى لا يتصادم مع IDs الحقيقية.
    final expenseRows = expenses
        .where((e) {
          if (_search.isNotEmpty) {
            return (e.note ?? '').contains(_search);
          }
          return true;
        })
        .map((e) => ActivityRow(
              id: 900000000 + e.id,
              actionType: 'EXPENSE_ADD',
              actionDescription: e.note ?? 'actions.expense'.tr(),
              amount: e.amount,
              adminUsername: null,
              actingEmployeeFullName: e.actingEmployeeUsername,
              targetName: null,
              createdAt: e.expenseDate,
            ))
        .toList();

    // ندمج ونرتّب DESC حسب createdAt (نص ISO / YYYY-MM-DD).
    final merged = [...r.rows, ...expenseRows]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    setState(() {
      _merged = null;
      _loading = false;
      _rows = merged;
      _error = r.ok ? null : (r.error ?? 'common.load_failed'.tr());
      _visibleCount = kReportPageStep;
    });
  }

  static String _fmt(DateTime? d) {
    if (d == null) return '';
    String p(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)}';
  }

  // ترتيب أعمدة Excel/PDF المطلوب (2026-07-12): اسم المشترك بالعربي أولاً
  // → يوزر → مبلغ → تاريخ → وصف → نوع (عربي) → منفّذ.
  List<List<String>> get _exportRows => [
        for (final e in _visibleRows)
          [
            if (_mergedOn) MergedMode.companyOf(e.key)?.name ?? '',
            e.row.userFullName ?? e.row.targetName ?? e.row.userUsername ?? '',
            e.row.userUsername ?? '',
            e.row.amount == 0 ? '' : e.row.amount.toString(),
            exportTime(e.row.createdAt),
            (e.row.actionDescription ?? '').replaceAll('\n', ' '),
            arabicActionLabel(e.row.actionType, e.row.actionDescription ?? ''),
            e.row.actingEmployeeFullName ?? e.row.adminUsername ?? '',
          ],
      ];

  static const List<double> _pdfWeights = [2.2, 1.4, 1.2, 1.4, 2.6, 1.1, 1.3];

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final visible = _visibleRows;
    final shown = _visibleCount.clamp(0, visible.length);
    final remaining = visible.length - shown;
    final pageRows = visible.isEmpty
        ? const <({String? key, ActivityRow row})>[]
        : visible.take(_visibleCount).toList();
    final merged = _mergedOn ? _merged : null;
    final mergedAll = merged != null && MergedMode.focused == null;

    return ReportPermissionGate(
      permission: 'reports.activity_log',
      title: 'reports.activity_log'.tr(),
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(
              'reports.activity_log'.tr(),
              style:
                  AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
            ),
            iconTheme: IconThemeData(color: AppColors.textHi),
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.sm),
                child: Column(
                  children: [
                    // «كل الشركات»: الشركات بعدد حركات كلٍّ منها، ومن لم يُقرأ ولماذا
                    if (merged != null) ...[
                      MergedCompanyStrip(
                        countOf: merged.countOf,
                        total: merged.total,
                        problemOf: (c) => merged.problemOf(c,
                            failedLabel: 'merged.chip_failed'.trm(), unsupportedLabel: 'merged.web_only'.trm()),
                        note: _mergedNote(merged),
                      ),
                      const SizedBox(height: Sp.md),
                    ],
                    DateRangeChipBar(
                      value: _range,
                      onChanged: (r) {
                        setState(() => _range = r);
                        _load();
                      },
                    ),
                    const SizedBox(height: Sp.sm),
                    TextField(
                      controller: _searchCtrl,
                      onSubmitted: (v) {
                        _search = v.trim();
                        _load();
                      },
                      decoration: InputDecoration(
                        hintText: 'reports.search_hint'.tr(),
                        hintStyle: AppType.input(color: AppColors.textLow),
                        prefixIcon: Icon(LucideIcons.search300,
                            size: 18, color: AppColors.textMid),
                        filled: true,
                        fillColor: AppColors.surfaceInput,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(R.sm),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(R.sm),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                    const SizedBox(height: Sp.sm),
                    ReportFiltersPanel(
                      // «كل الشركات»: قوائم المدراء والموظّفين للشركة المفتوحة وحدها — تُخفى
                      key: ValueKey(_mergedOn),
                      includeActionManager: !_mergedOn,
                      includeUserManager: !_mergedOn,
                      includeEmployee: !_mergedOn,
                      value: _filters,
                      onChanged: (v) {
                        setState(() {
                          _filters = v;
                          _visibleCount = kReportPageStep;
                        });
                        _load();
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _load,
                  color: AppColors.brand,
                  child: _loading
                      ? const LookLoading(child: Center(child: CircularProgressIndicator()))
                      : _error != null
                          ? _errorState()
                          : _base.isEmpty
                              ? _emptyState()
                              : ListView(
                                  padding: const EdgeInsets.fromLTRB(
                                      Sp.lg, Sp.sm, Sp.lg, Sp.huge),
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: ReportStatsBar(
                                            totalItems: visible.length,
                                            shown: shown,
                                          ),
                                        ),
                                        ReportExportBar(
                                          title: 'reports.activity_log'.tr(),
                                          subtitle:
                                              '${_dateStr(_range.from)} → ${_dateStr(_range.to)}',
                                          fileNameBase: 'activity_log',
                                          columns: [
                                            if (_mergedOn) 'merged.col_company'.trm(),
                                            'reports.col_subscriber'.tr(),
                                            'reports.col_username'.tr(),
                                            'reports.col_amount'.tr(),
                                            'reports.col_date'.tr(),
                                            'reports.col_description'.tr(),
                                            'reports.col_type'.tr(),
                                            'reports.col_executor'.tr(),
                                          ],
                                          columnWeights: [if (_mergedOn) 1.4, ..._pdfWeights],
                                          rows: _exportRows,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: Sp.sm),
                                    for (final e in pageRows) ...[
                                      // «كل الشركات»: شركة الحركة فوق سطرها
                                      if (mergedAll && e.key != null)
                                        Padding(
                                          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 2),
                                          child: CompanyTag(companyKey: e.key!, fontSize: 11),
                                        ),
                                      if (e.row case final r)
                                      ReportLogTile(
                                        actionType: r.actionType,
                                        description: r.actionDescription ?? '',
                                        amount: r.amount,
                                        adminUsername: r.adminUsername,
                                        employeeFullName:
                                            r.actingEmployeeFullName,
                                        subscriberFullName: r.userFullName,
                                        subscriberUsername: r.userUsername,
                                        targetName:
                                            r.targetName ?? r.userUsername,
                                        createdAt: r.createdAt,
balanceAfter: r.balanceAfter,
                                      ),
                                      const SizedBox(height: 4),
                                    ],
                                    if (remaining > 0)
                                      ReportLoadMore(
                                        remaining: remaining,
                                        onTap: () => setState(() =>
                                            _visibleCount += kReportPageStep),
                                      ),
                                  ],
                                ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState() => ListView(
        children: [
          const SizedBox(height: Sp.huge * 2),
          Center(
            child: Column(
              children: [
                Icon(LucideIcons.fileText300, size: 36, color: AppColors.textLow),
                const SizedBox(height: 10),
                Text('reports.no_activities_period'.tr(),
                    style: AppType.label(color: AppColors.textMid)),
              ],
            ),
          ),
        ],
      );

  Widget _errorState() => ListView(
        children: [
          const SizedBox(height: Sp.huge),
          Center(
            child: Column(
              children: [
                Icon(LucideIcons.triangleAlert300,
                    size: 32, color: AppColors.error),
                const SizedBox(height: 8),
                Text(_error!,
                    style: AppType.subtitle(color: AppColors.textMid)),
                const SizedBox(height: Sp.md),
                ElevatedButton.icon(
                  onPressed: _load,
                  icon: const Icon(LucideIcons.refreshCw300, size: 16),
                  label: Text('common.retry'.tr()),
                ),
              ],
            ),
          ),
        ],
      );

  static String _dateStr(DateTime? d) {
    if (d == null) return '';
    String p(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)}';
  }
}
