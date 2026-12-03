import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/reports_api.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_report_loader.dart';
import '../../widgets/company_tag.dart';
import '../../widgets/merged_company_strip.dart';
import '../../core/util/server_time.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'widgets/report_export.dart';
import 'widgets/report_filters.dart';
import 'widgets/report_pagination.dart';
import 'widgets/report_permission_gate.dart';
import '../desktop/desk_widgets.dart';
import '../../core/widgets/copyable.dart';
import '../../services/merged_text.dart';
import '../../core/util/bytes_format.dart';
import '../../core/util/fit_hint.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// تقرير الجلسات — الـonline حالياً + history.
/// Toggle بين "متصلون الآن" و "كل الجلسات (أحدث 200)".
///
/// [initialUsername] = «سجلّ الجلسات» من نافذة مشترك: يفتح على «الكلّ» مبحوثاً
/// باسم دخوله كاملاً — SAS4 يفلتر UserSessions به، وايرث لنك تعطي سجلّ ذلك
/// المشترك من `usersession/user` (آخر ٣٠ يوماً — مؤكَّد حيّاً).
class SessionsReportScreen extends StatefulWidget {
  const SessionsReportScreen({super.key, this.initialUsername, this.companyKey});

  final String? initialUsername;

  /// «كل الشركات»: «سجلّ الجلسات» لمشتركٍ من شركةٍ غير المفتوحة — يُطلب من شركته (موجَّهاً) لا من المفتوحة.
  final String? companyKey;

  @override
  State<SessionsReportScreen> createState() => _SessionsReportScreenState();
}

class _SessionsReportScreenState extends State<SessionsReportScreen> {
  bool _onlineOnly = true;
  List<SessionRow> _rows = const [];
  bool _loading = true;
  String? _error;

  /// سجلّ الجلسات المنتهية غير متاح لهذه الشركة (علم الخادم) — يُعرض
  /// تنبيهاً فوق «الكلّ» فلا يُظنّ أنّ المشتركين لم يتّصلوا قطّ.
  String? _historyNote;
  int _visibleCount = kReportPageStep;
  final _searchCtrl = TextEditingController();
  String _searchField = 'username'; // username / ip / mac
  String _searchValue = '';

  /// فلتر مدير المستخدم — client-side (SAS4 sessions ما تستقبل هذا الـparam).
  ReportFilters _filters = const ReportFilters();

  // ── «كل الشركات» (٧ نوفمبر — المالك: «التقارير… بنفس فكرة عرض المشتركين والاختيار بين الكل وشركة»): الشاشة نفسها، وشريط
  // الشركات أعلاها بعدد جلسات كلٍّ منها، وكلّ جلسةٍ بشارة شركتها. جلسات كلّ شركةٍ بطلبٍ موجَّه لها (ساس وايرث لنك — الخادم
  // لا يوجّه الجلسات لغيرهما فتُسمّى)، والمتعذّرة تُسمّى في سطر الشريط. فلتر المدير لقوائم الشركة المفتوحة فيُخفى هنا.
  // سجلّ مشتركٍ بعينه (من نافذته) ليس «كل الشركات»: يُطلب من شركته وحدها ([SessionsReportScreen.companyKey]).
  bool get _mergedOn => MergedMode.active.value && widget.initialUsername == null;
  MergedReport<SessionRow>? _merged;
  int _gen = 0;

  static bool _servesSessions(MergedCompany c) =>
      c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink;

  /// الصفوف المعروضة — كلٌّ بمفتاح شركته في «كل الشركات» (الأحدث أوّلاً بين الشركات)، وبلا مفتاحٍ خارجها.
  List<({String? key, SessionRow row})> get _shown {
    final m = _merged;
    if (_mergedOn && m != null) {
      final rows = [for (final e in m.rowsFor(MergedMode.focused?.key)) (key: e.key as String?, row: e.row)];
      int at(SessionRow s) => parseSasLocal((s.startedAt ?? '').trim())?.millisecondsSinceEpoch ?? 0;
      rows.sort((a, b) => at(b.row).compareTo(at(a.row)));
      return rows;
    }
    return [for (final s in _visibleRows) (key: null, row: s)];
  }

  void _onMergedMode() {
    if (!mounted || widget.initialUsername != null) return;
    _merged = null;
    _filters = const ReportFilters();
    _load();
  }

  void _onMergedFocus() {
    if (mounted && _mergedOn) setState(() => _visibleCount = kReportPageStep);
  }

  /// رأس الملفّ (المالك ٢٢ نوفمبر: «يطلع على حسب الفلاتر»): المتّصلون أم السجلّ، البحث، مدير المشترك، الشركات، وما لم يُقرأ كاملاً —
  /// الساس يعطي حتى 2000 صفّ للطلب، فبلوغها يُقال لا يُصدَّر كأنّه الكلّ.
  List<String> _exportDetails(int count) {
    final m = _mergedOn ? _merged : null;
    final um = _filters.userManager;
    return [
      _onlineOnly ? tl('المتّصلون الآن') : tl('سجلّ الجلسات'),
      if (m != null) tl('الشركات: {0}', [[for (final p in m.parts) if (p.ok) p.company.name].join(tl('، '))]),
      if (m != null && m.parts.any((p) => !p.ok && !p.unsupported))
        tl('خارج الملفّ: {0}', [[for (final p in m.parts) if (!p.ok && !p.unsupported) p.company.name].join(tl('، '))]),
      if (_searchValue.trim().isNotEmpty)
        tl('بحث ({0}): «{1}»', [_searchField == 'ip' ? 'IP' : (_searchField == 'mac' ? 'MAC' : tl('اليوزر')), _searchValue.trim()]),
      if (um != null && um.isNotEmpty) tl('مدير المشترك: {0}', [um]),
      tl('عدد الصفوف: {0}', [count]),
      if (_historyNote != null && !_onlineOnly) tl('ملاحظة: {0}', [_historyNote]),
      if (m == null && _rows.length >= 2000) tl('ناقص: بلغ الحدّ (2000 صفّ من الساس) — ضيّق البحث لترى الباقي'),
      if (m != null)
        for (final p in m.parts)
          if (p.ok && (p.rows?.length ?? 0) >= 2000) tl('ناقص («{0}»): بلغت 2000 صفّ من الساس', [p.company.name]),
    ];
  }

  List<SessionRow> get _visibleRows {
    final um = _filters.userManager;
    if (um == null || um.isEmpty) return _rows;
    return _rows.where((s) => s.userManager == um).toList();
  }

  @override
  void initState() {
    super.initState();
    final u = widget.initialUsername?.trim() ?? '';
    if (u.isNotEmpty) {
      _onlineOnly = false;
      _searchField = 'username';
      _searchValue = u;
      _searchCtrl.text = u;
    }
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
    Future<({bool ok, List<SessionRow> rows, String? error, String? note})> fetch() => ReportsApi.sessions(
          onlineOnly: _onlineOnly,
          limit: 2000,
          username: _searchField == 'username' ? _searchValue : null,
          ip: _searchField == 'ip' ? _searchValue : null,
          mac: _searchField == 'mac' ? _searchValue : null,
        );
    if (_mergedOn) {
      final m = await loadMergedReport<SessionRow>(perms: const ['reports.sessions'], supports: _servesSessions, fetch: (_) => fetch());
      if (!mounted || gen != _gen || !_mergedOn) return;
      setState(() {
        _loading = false;
        _merged = m;
        _rows = const [];
        // كلّها لم تُقرأ ⇒ حالة الخطأ (وأسبابها بأسمائها في سطر الشريط فوقها)
        _error = m.parts.any((p) => p.ok) ? null : 'common.load_failed'.tr();
        _historyNote = null;
        _visibleCount = kReportPageStep;
      });
      return;
    }
    final r = await CompanyRoute.run(widget.companyKey, fetch);
    if (!mounted || gen != _gen || _mergedOn) return;
    setState(() {
      _merged = null;
      _loading = false;
      _rows = r.rows;
      _error = r.ok ? null : (r.error ?? 'common.load_failed'.tr());
      _historyNote = r.ok ? r.note : null;
      _visibleCount = kReportPageStep;
    });
  }

  // الـexport يعكس الفلتر (visible فقط) — و«كل الشركات» بعمود الشركة أوّلاً.
  List<List<String>> get _exportRows => [
        for (final e in _shown)
          [
            if (_mergedOn) MergedMode.companyOf(e.key)?.name ?? '',
            e.row.username ?? '',
            e.row.ipAddress ?? '',
            e.row.mac ?? '',
            e.row.userManager ?? '',
            _humanBytes(e.row.bytesIn),
            _humanBytes(e.row.bytesOut),
            e.row.startedAt ?? '',
            e.row.endedAt ?? '',
            e.row.isOnline
                ? 'subscribers.status_online'.tr()
                : 'subscribers.status_expired'.tr(),
          ],
      ];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final visible = _shown;
    final shown = _visibleCount.clamp(0, visible.length);
    final remaining = visible.length - shown;
    final pageRows = visible.isEmpty
        ? const <({String? key, SessionRow row})>[]
        : visible.take(_visibleCount).toList();
    final merged = _mergedOn ? _merged : null;

    return ReportPermissionGate(
      permission: 'reports.sessions',
      title: 'reports.sessions'.tr(),
      // سجلّ مشتركٍ بعينه (من نافذته): صلاحيّته في صفحة المشترك («كل الصفحات» للموظّف)؛ التقرير العامّ كما كان
      companyKey: widget.initialUsername != null ? widget.companyKey : null,
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(
              'reports.sessions'.tr(),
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
                    // «كل الشركات»: الشركات بعدد جلسات كلٍّ منها، ومن لم يُقرأ ولماذا
                    if (merged != null) ...[
                      MergedCompanyStrip(
                        countOf: merged.countOf,
                        total: merged.total,
                        problemOf: (c) => merged.problemOf(c,
                            failedLabel: 'merged.chip_failed'.trm(), unsupportedLabel: tl('بلا جلسات')),
                        note: merged.noteFor(MergedMode.focused?.key,
                            unsupportedText: tl('لا تقرير جلساتٍ لنوعها'),
                            missingText: 'merged.missing'.trm(args: [merged.missing.map((c) => c.name).join(tl('، '))])),
                      ),
                      const SizedBox(height: Sp.md),
                    ],
                    // سجلّ مشتركٍ من شركةٍ غير المفتوحة: شركته
                    if (widget.companyKey != null && MergedMode.active.value) ...[
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: CompanyTag(companyKey: widget.companyKey!, fontSize: 12.5),
                      ),
                      const SizedBox(height: Sp.sm),
                    ],
                    SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(
                          value: true,
                          label: Text('reports.online_now'.tr()),
                          icon: const Icon(LucideIcons.wifi300, size: 14),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text('common.all'.tr()),
                          icon: const Icon(LucideIcons.history300, size: 14),
                        ),
                      ],
                      selected: {_onlineOnly},
                      showSelectedIcon: false,
                      onSelectionChanged: (s) {
                        HapticFeedback.selectionClick();
                        setState(() => _onlineOnly = s.first);
                        _load();
                      },
                    ),
                    const SizedBox(height: Sp.sm),
                    // شريط بحث + منتقي حقل (username / ip / mac).
                    Row(
                      children: [
                        Expanded(
                          // التلميح لا يُبتر (أضيق شاشة بجانب منتقي الحقل: «بحث باسم المستخدم…» كان «بحث باسم المس…»): أطول صيغةٍ تتّسع
                          child: LayoutBuilder(builder: (context, c) => TextField(
                            controller: _searchCtrl,
                            onSubmitted: (v) {
                              _searchValue = v.trim();
                              _load();
                            },
                            decoration: InputDecoration(
                              hintText: fittingHint(
                                context,
                                maxWidth: c.maxWidth - 48 - 48 - 24,
                                style: AppType.input(color: AppColors.textLow),
                                candidates: [
                                  _searchField == 'username'
                                      ? 'reports.search_by_username'.tr()
                                      : _searchField == 'ip'
                                          ? 'reports.search_by_ip'.tr()
                                          : 'reports.search_by_mac'.tr(),
                                  tl('بحث'),
                                ],
                              ),
                              hintStyle:
                                  AppType.input(color: AppColors.textLow),
                              prefixIcon: Icon(LucideIcons.search300,
                                  size: 18, color: AppColors.textMid),
                              suffixIcon: _searchValue.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: Icon(LucideIcons.x300,
                                          size: 16, color: AppColors.textMid),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        _searchValue = '';
                                        _load();
                                      },
                                    ),
                              filled: true,
                              fillColor: AppColors.surfaceInput,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(R.sm),
                                borderSide: BorderSide(color: AppColors.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(R.sm),
                                borderSide: BorderSide(color: AppColors.border),
                              ),
                            ),
                          )),
                        ),
                        const SizedBox(width: 6),
                        _SearchFieldPicker(
                          current: _searchField,
                          onChange: (v) {
                            setState(() {
                              _searchField = v;
                              _searchCtrl.clear();
                              _searchValue = '';
                            });
                            _load();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
                child: Column(
                  children: [
                    // فلتر مدير المستخدم فقط (لا actionManager/employee/actionTypes
                    // لأن مصدر الجلسات هو SAS4 UserSessions، ليس activity_logs).
                    // «كل الشركات»: قائمة المدراء للشركة المفتوحة وحدها ⇒ يُخفى
                    if (!_mergedOn)
                    ReportFiltersPanel(
                      value: _filters,
                      includeActionTypes: false,
                      includeActionManager: false,
                      includeEmployee: false,
                      onChanged: (v) {
                        setState(() {
                          _filters = v;
                          _visibleCount = kReportPageStep;
                        });
                      },
                    ),
                    if (!_onlineOnly && _historyNote != null) ...[
                      const SizedBox(height: Sp.sm),
                      _HistoryNote(text: _historyNote!),
                    ],
                    const SizedBox(height: Sp.sm),
                    Row(
                      children: [
                        Icon(LucideIcons.activity300,
                            size: 14, color: AppColors.textMid),
                        const SizedBox(width: 6),
                        Text(
                          _loading
                              ? '...'
                              : '${visible.length} ${_onlineOnly ? 'reports.online_users'.tr() : 'reports.session_singular'.tr()}',
                          style: AppType.muted().copyWith(fontSize: 12.5),
                        ),
                      ],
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
                          : visible.isEmpty
                              ? _emptyState()
                              : ListView(
                                  padding: const EdgeInsets.fromLTRB(
                                      Sp.lg, 0, Sp.lg, Sp.huge),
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
                                          title: _onlineOnly
                                              ? 'reports.online_sessions'.tr()
                                              : 'reports.all_sessions'.tr(),
                                          subtitle:
                                              '${'reports.row_count'.tr()}: ${visible.length}',
                                          fileNameBase: _onlineOnly
                                              ? 'sessions_online'
                                              : 'sessions_all',
                                          details: _exportDetails(visible.length),
                                          columns: [
                                            if (_mergedOn) 'merged.col_company'.trm(),
                                            'reports.col_username'.tr(),
                                            'IP',
                                            'MAC',
                                            'reports.col_manager'.tr(),
                                            'subscribers.label_download'.tr(),
                                            'subscribers.label_upload'.tr(),
                                            'reports.col_start'.tr(),
                                            'reports.col_end'.tr(),
                                            'subscribers.status'.tr(),
                                          ],
                                          rows: _exportRows,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: Sp.sm),
                                    for (final e in pageRows) ...[
                                      _sessionTile(e.row, company: e.key),
                                      const SizedBox(height: 6),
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

  Widget _sessionTile(SessionRow s, {String? company}) {
    final online = s.isOnline;
    final dot = online ? AppColors.success : AppColors.textLow;
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: dot.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Icon(online ? LucideIcons.wifi300 : LucideIcons.wifiOff300,
                size: 16, color: dot),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // اليوزر والـIP والماك تُنسخ بالضغط المطوّل أو الزرّ الأيمن — المالك ٢٤ أكتوبر.
                Copyable(
                  label: tl('اسم المستخدم'),
                  value: s.username,
                  child: Text(
                    s.username ?? '—',
                    style: AppType.label(color: AppColors.textHi)
                        .copyWith(fontSize: 13, fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (s.ipAddress != null && s.ipAddress!.isNotEmpty) ...[
                      Icon(LucideIcons.wifi300,
                          size: 10, color: AppColors.textLow),
                      const SizedBox(width: 3),
                      Copyable(
                        label: 'IP',
                        value: s.ipAddress,
                        child: Text(s.ipAddress!,
                            style: AppType.muted().copyWith(fontSize: 10.5)),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (s.userManager != null && s.userManager!.isNotEmpty) ...[
                      Icon(LucideIcons.shield300,
                          size: 10, color: AppColors.textLow),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(s.userManager!,
                            style: AppType.muted().copyWith(fontSize: 10.5),
                            overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ],
                ),
                if (s.mac != null && s.mac!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(LucideIcons.smartphone300,
                          size: 10, color: AppColors.textLow),
                      const SizedBox(width: 3),
                      Copyable(
                        label: tl('الماك'),
                        value: s.mac,
                        child: Text(
                          'MAC: ${s.mac!}',
                          style: AppType.muted().copyWith(
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (sessionSpanText(s) case final span?) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(LucideIcons.clock300,
                          size: 10, color: AppColors.textLow),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          span,
                          textDirection: TextDirection.ltr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.muted().copyWith(fontSize: 10.5),
                        ),
                      ),
                    ],
                  ),
                ],
                // «كل الشركات»: شركة الجلسة
                if (company != null) ...[
                  const SizedBox(height: 3),
                  CompanyTag(companyKey: company),
                ],
                if (s.bytesIn > 0 || s.bytesOut > 0) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(LucideIcons.arrowDown300,
                          size: 10, color: AppColors.brand),
                      const SizedBox(width: 3),
                      Text(_humanBytes(s.bytesIn),
                          style: AppType.muted().copyWith(
                              fontSize: 10.5, color: AppColors.brand)),
                      const SizedBox(width: 10),
                      Icon(LucideIcons.arrowUp300,
                          size: 10, color: AppColors.warning),
                      const SizedBox(width: 3),
                      Text(_humanBytes(s.bytesOut),
                          style: AppType.muted().copyWith(
                              fontSize: 10.5, color: AppColors.warning)),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _humanBytes(num b) => formatBytes(b);

  Widget _emptyState() => ListView(
        children: [
          const SizedBox(height: Sp.huge * 2),
          Center(
            child: Column(
              children: [
                Icon(LucideIcons.wifiOff300, size: 36, color: AppColors.textLow),
                const SizedBox(height: 10),
                Text(
                    _onlineOnly
                        ? 'reports.no_online'.tr()
                        : 'reports.no_sessions'.tr(),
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
}

/// متى كانت الجلسة **المنتهية**: «2026/10/17 21:05 → 10/18 02:40» (ونهايةٌ في
/// اليوم نفسه بساعتها وحدها: «… 08:00 → 13:30») — مختصرةٌ فتتّسع على ٣٢٠،
/// والتاريخ الكامل في التصدير. والحيّة بلا سطر (حالتها «متصل»). توقيت
/// الساس/ايرث لنك عارٍ بتوقيت بغداد فيُقرأ محلّيّاً ([parseSasLocal])، والصفريّ
/// «0000-…» غيابٌ لا تاريخ.
@visibleForTesting
String? sessionSpanText(SessionRow s) {
  if (s.isOnline) return null;
  DateTime? at(String? raw) {
    final v = raw?.trim() ?? '';
    if (v.isEmpty || v.startsWith('0000')) return null;
    return parseSasLocal(v);
  }

  String two(int n) => n.toString().padLeft(2, '0');
  String hm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';
  String full(DateTime t) => '${t.year}/${two(t.month)}/${two(t.day)} ${hm(t)}';

  final start = at(s.startedAt);
  final end = at(s.endedAt);
  if (start == null && end == null) return null;
  if (start == null) return full(end!);
  if (end == null) return full(start);
  final sameDay = start.year == end.year &&
      start.month == end.month &&
      start.day == end.day;
  final tail = sameDay ? hm(end) : '${two(end.month)}/${two(end.day)} ${hm(end)}';
  return '${full(start)} → $tail';
}

/// تنبيه «الجلسات المنتهية غير متاحة» — خافتٌ بنغمة المعلومة لا الخطأ.
class _HistoryNote extends StatelessWidget {
  const _HistoryNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const tone = AppTone.info;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: tone.softBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: tone.softBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(LucideIcons.info300, size: 15, color: tone.fill),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              text,
              style: AppType.muted(color: tone.onSoft)
                  .copyWith(fontSize: 11.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// منتقي حقل البحث في الجلسات (username / IP / MAC).
class _SearchFieldPicker extends StatelessWidget {
  const _SearchFieldPicker({required this.current, required this.onChange});
  final String current;
  final ValueChanged<String> onChange;

  // ملاحظة: اسم الحقل هنا مفتاح ترجمة، نستدعي .tr() عند العرض في itemBuilder.
  static const _fields = [
    ('username', 'reports.field_name', LucideIcons.user300),
    ('ip', 'IP', LucideIcons.globe300),
    ('mac', 'MAC', LucideIcons.wifi300),
  ];

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return PopupMenuButton<String>(
      tooltip: 'reports.search_field'.tr(),
      onSelected: onChange,
      itemBuilder: (_) => [
        for (final f in _fields)
          PopupMenuItem(
            value: f.$1,
            child: Row(
              children: [
                Icon(f.$3, size: 14, color: AppColors.textMid),
                const SizedBox(width: 8),
                Text(f.$2.startsWith('reports.') ? f.$2.tr() : f.$2),
              ],
            ),
          ),
      ],
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        )),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              current == 'username'
                  ? LucideIcons.user300
                  : current == 'ip'
                      ? LucideIcons.globe300
                      : LucideIcons.wifi300,
              size: 15,
              color: AppColors.textMid,
            ),
            const SizedBox(width: 4),
            Icon(LucideIcons.chevronDown300, size: 12, color: AppColors.textLow),
          ],
        ),
      ),
    );
  }
}
