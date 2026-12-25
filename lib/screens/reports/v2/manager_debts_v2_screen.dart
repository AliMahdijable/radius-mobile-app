import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/manager_movements_api.dart';
import '../../../api/merged_dashboard_api.dart';
import '../../../core/util/ar_date.dart';
import '../../../core/util/order_rules.dart';
import '../../../core/util/server_time.dart';
import '../../../models/merged_company.dart';
import '../../../services/merged_manager_debts.dart';
import '../../../services/merged_mode.dart';
import '../../../services/merged_text.dart';
import '../../../services/permissions_service.dart';
import '../../../services/provider_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../widgets/report_export.dart';
import '../widgets/report_permission_gate.dart';
import 'debt_age.dart';
import 'manager_debts_view.dart';
import 'report_kit.dart';
import 'report_period.dart';
import 'report_prefs.dart';
import 'report_sheets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «ديون المدراء» على الشكل الموحّد (٢٢ نوفمبر — «اكمل كلشي»): الفترة («كل الفترات» أوّل مرّة كما كان) ← الشركات ← الفلاتر (النوع)
/// ← «حسب الشركة» ← «إيرادات مستحصَلة» ← المتبقّي (SAS، أخرى، الإجمالي) والمدينون ← «قسّم حسب» المدير/النوع/اليوم ← الحركات يوماً
/// يوماً وبحث المدير (يحصر المجاميع كما كان) ← التصدير بالفلاتر حرفاً. القراءة بالمحمّل الكامل (loadCompanyManagerDebts: 300 مدير ×
/// 500 حركة)، وما لم يُقرأ كاملاً يُسمّى، والمتعذّرة لا تُجمع صفراً. المنطق في [ManagerDebtsView] منقولٌ حرفاً من الشاشة السابقة.
class ManagerDebtsV2Screen extends StatefulWidget {
  const ManagerDebtsV2Screen({super.key});

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  State<ManagerDebtsV2Screen> createState() => _ManagerDebtsV2State();
}

class _Co {
  _Co(this.c, {this.data, this.reason, this.loading = false});
  final MergedCompany? c; // null = المفتوحة
  CompanyManagerDebts? data;
  String? reason;
  bool loading;

  bool get included => !loading && data != null && !data!.noSubAdmins && reason == null;
}

class _ManagerDebtsV2State extends State<ManagerDebtsV2Screen> {
  static const _id = 'manager_debts';
  static const _perm = 'reports.manager_debts';
  static const _page = 40;
  static String get _noSubAdmins => tl('بلا مدراء فرعيّين');

  /// السبب المحفوظ في حالة الشاشة قد كُتب قبل تبديل لغة التطبيق — يُعرف بأيّ اللغتين ([tlSame]).
  static bool _isNoSub(String? reason) => tlSame(reason, 'بلا مدراء فرعيّين');
  static const _open = '·open';

  RpFilterValue? _f;
  bool _requested = false;
  int _seq = 0;
  final _cos = <String, _Co>{};
  String _q = '';
  int _tab = 0;
  bool _tabAll = false;
  int _visible = _page;

  /// «رتّب حسب» فوق الحركات (المالك ٢٣ نوفمبر) — القواعد كالموقع حرفاً (core/util/order_rules.dart)، والمفتاح نفسه.
  static List<OrderField> get _rowFields => _rowFieldsTl.value;
  static final _rowFieldsTl = TlMemo(() => [
    rpDateField,
    OrderField('amount', tl('المبلغ'), OrderKind.number),
    OrderField('manager', tl('المدير'), OrderKind.text),
    OrderField('type', tl('النوع'), OrderKind.text),
  ]);
  OrderValue _rowSort = rpDateDesc;

  bool get _merged => MergedMode.active.value;
  DateTime get _now => ManagerDebtsV2Screen.clock();
  bool get _all => _f!.range.preset == RpPreset.all;

  /// الأقسام الفرعيّة المطويّة (المالك ٢٢ نوفمبر: «المهمّات تظهر والفرعيّة هو ينقر عليها ويظهرها»).
  late final _folds = RpFolds(_id, const {});
  RpFold _fold(String s) => _folds.fold(s, setState);

  @override
  void initState() {
    super.initState();
    unawaited(_folds.load().then((_) {
      if (mounted) setState(() {});
    }));
    unawaited(OrderPrefs.load(OrderPrefs.rowsKey(_id), _rowFields, rpDateDesc).then((v) {
      if (mounted && v != _rowSort) setState(() => _rowSort = v);
    }));
    PermissionsService.changes.addListener(_onPerms);
    MergedMode.active.addListener(_onMerged);
    unawaited(_start());
  }

  @override
  void dispose() {
    PermissionsService.changes.removeListener(_onPerms);
    MergedMode.active.removeListener(_onMerged);
    super.dispose();
  }

  Future<void> _start() async {
    final f = await RpPrefs.load(_id, now: _now, fallback: RpPreset.all);
    if (!mounted) return;
    setState(() => _f = f.copyWith(compare: false, managers: const {}, employees: const {}));
    if (Perms.has(_perm)) {
      _requested = true;
      _load();
    }
  }

  void _onPerms() {
    if (!mounted || _requested || _f == null || !Perms.has(_perm)) return;
    _requested = true;
    _load();
  }

  void _onMerged() {
    if (!mounted || _f == null) return;
    setState(() {
      _cos.clear();
      _tab = 0;
    });
    if (_requested) _load();
  }

  void _apply(RpFilterValue v) {
    final f = v.copyWith(compare: false, managers: const {}, employees: const {});
    setState(() {
      _f = f;
      _visible = _page;
    });
    unawaited(RpPrefs.save(_id, f));
    _load();
  }

  String? _day(DateTime d) => _all ? null : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  List<MergedCompany> get _countable => MergedDashboardApi.countable();

  List<MergedCompany> get _picked {
    final all = _countable;
    final sel = _f!.companies;
    final picked = sel.isEmpty ? all : all.where((c) => sel.contains(c.key)).toList();
    return picked.isEmpty ? all : picked;
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final f = _f!;
    final from = _day(f.range.from), to = _day(f.range.to);
    if (!_merged) {
      setState(() {
        _cos
          ..clear()
          ..[_open] = _Co(null, loading: true);
      });
      // للمفتوحة صراحةً (لا لقسم «المدراء» ظاهرٍ لشركةٍ أخرى ببادئاته)
      final r = await CompanyRoute.runOpen(() => loadCompanyManagerDebts(from: from, to: to, earthlink: ProviderService.isEarthlink));
      if (!mounted || seq != _seq || _merged) return;
      setState(() => _cos[_open] = _Co(null, data: r.data, reason: r.data == null ? (r.error ?? tl('تعذّر جلب ديون المدراء الآن')) : null));
      return;
    }
    final cs = _picked;
    setState(() {
      _cos.clear();
      for (final c in cs) {
        _cos[c.key] = _Co(c, loading: true);
      }
      _visible = _page;
    });
    await Future.wait([
      for (final c in cs)
        (() async {
          // ايرث لنك أيضاً (٢٣ نوفمبر — المالك: «ليش الايرثلنك… ما تصير بنفس الصيغة بيها ديون مدراء؟»): مدراؤها حساباتها التابعة
          if (c.provider != MergedProvider.sas4 && c.provider != MergedProvider.earthlink) {
            setState(() => _cos[c.key] = _Co(c, reason: _noSubAdmins));
            return;
          }
          if (MergedMode.pagePermAny(c.key, const [_perm]) == false) {
            setState(() => _cos[c.key] = _Co(c, reason: MergedMode.noAccess(tl('ديون مدرائها'))));
            return;
          }
          final r = await CompanyRoute.run(
              c.key, () => loadCompanyManagerDebts(from: from, to: to, earthlink: c.provider == MergedProvider.earthlink));
          if (!mounted || seq != _seq) return;
          setState(() => _cos[c.key] = _Co(c, data: r.data, reason: r.data == null ? (r.error ?? tl('تعذّر جلب ديون مدرائها الآن')) : null));
        })(),
    ]);
  }

  void _retry(String key) {
    final co = _cos[key];
    if (co == null || co.c == null) return;
    setState(() => _cos[key] = _Co(co.c, loading: true));
    final f = _f!;
    final seq = _seq;
    unawaited(() async {
      final r = await CompanyRoute.run(
          co.c!.key,
          () => loadCompanyManagerDebts(
              from: _day(f.range.from), to: _day(f.range.to), earthlink: co.c!.provider == MergedProvider.earthlink));
      if (!mounted || seq != _seq) return; // تغيّرت الفلاتر أثناءها ⇒ قراءتها القديمة لا تدخل
      setState(() => _cos[key] = _Co(co.c, data: r.data, reason: r.data == null ? (r.error ?? tl('تعذّر جلب ديون مدرائها الآن')) : null));
    }());
  }

  // ═══════════════ ما يُرسم ═══════════════

  List<_Co> get _inc => [for (final co in _cos.values) if (co.included) co];

  /// حركات الشركات المقروءة مرتّبةً — تُبنى مرّةً لكلّ قراءةٍ وفترة (الحساب الكبير: 300 مدير × 500 حركة) لا مع كلّ حرف بحث.
  List<MgrEvent>? _sorted;
  Object? _sortedOf;

  List<MgrEvent> _events() {
    final f = _f!;
    final tag = (f.range.key, [for (final co in _inc) co.data]);
    if (_sorted == null || !_sameTag(_sortedOf, tag)) {
      _sorted = <MgrEvent>[
        for (final co in _inc)
          ...ManagerDebtsView.eventsOf(co.data!.movements, co.data!.debts,
              from: _all ? null : f.range.from, to: _all ? null : f.range.to, companyKey: co.c?.key, sasDebt: co.data!.sasDebt),
      ]..sort((a, b) => b.date.compareTo(a.date));
      _sortedOf = tag;
    }
    return ManagerDebtsView.filter(_sorted!, f.types, _q);
  }

  static bool _sameTag(Object? a, (String, List<CompanyManagerDebts?>) b) {
    if (a is! (String, List<CompanyManagerDebts?>) || a.$1 != b.$1 || a.$2.length != b.$2.length) return false;
    for (var i = 0; i < b.$2.length; i++) {
      if (!identical(a.$2[i], b.$2[i])) return false;
    }
    return true;
  }

  /// شركاتٌ مقروءة لمدرائها دينٌ عند الساس — ايرث لنك لا (لا تعطي أرصدة حساباتها التابعة) ⇒ بلاها «متبقّي SAS» «—» لا صفر.
  bool get _hasSas => _inc.any((co) => co.data!.sasDebt);
  bool get _someNoSas => _inc.any((co) => !co.data!.sasDebt);
  double get _sas => _inc.fold<double>(0, (a, co) => co.data!.sasDebt ? a + ManagerDebtsView.sasOf(co.data!.managers, _q) : a);
  static String get _noSasNote => tl('ايرث لنك لا تعطي أرصدة التوابع');
  double get _custom => _inc.fold<double>(0, (a, co) => a + ManagerDebtsView.customOf(co.data!.summary, _q));
  int get _debtors => _inc.fold<int>(0, (a, co) => a + ManagerDebtsView.debtorsOf(co.data!.managers, co.data!.summary, _q));

  /// ما لم يدخل المجموع — باسمه (لا صفرٌ صامت): شركةٌ تعذّرت، دين مديرٍ لم يُقرأ، وما لم يُقرأ كاملاً.
  List<String> get _warnings {
    final out = <String>[];
    final failed = [
      for (final co in _cos.values)
        if (!co.loading && co.reason != null && !_isNoSub(co.reason) && co.c != null) '«${co.c!.name}»',
    ];
    if (failed.isNotEmpty) out.add('merged.not_in_sum'.trm(args: [failed.join(tl('، '))]));
    for (final co in _inc) {
      final n = ManagerDebtsView.unreadOf(co.data!.managers, _q);
      final name = co.c?.name;
      if (n > 0) {
        final text = tl('دين {0} مدير لم يُقرأ من الساس — خارج «متبقّي SAS»', [n]);
        out.add(name == null ? text : '«$name»: $text');
      }
      final d = co.data!;
      final parts = <String>[
        if (d.managersTotal > d.managers.length) tl('أوّل {0} مدير من {1}', [d.managers.length, d.managersTotal]),
        if (d.managers.length > kManagerMovementsCap) tl('حركات أوّل {0} مديراً', [kManagerMovementsCap]),
        if (d.movementsFailed > 0) tl('حركات {0} مدير لم تُقرأ', [d.movementsFailed]),
        if (d.movementsCapped > 0) tl('حركات {0} مدير بلغت {1} — أقدمها قد تنقص', [d.movementsCapped, kManagerMovementsLimit]),
      ];
      if (parts.isNotEmpty) out.add(tl('{0}لم يُقرأ كاملاً: {1}', [name == null ? '' : '«$name»: ', parts.join(' · ')]));
    }
    return out;
  }

  RpCompany _rp(MergedCompany c, {bool selected = true, String? note}) =>
      RpCompany(key: c.key, name: c.name, colorIndex: c.colorIndex, selected: selected, note: note);

  RpCompany? _coOf(MgrEvent e) {
    if (!_merged || e.companyKey == null) return null;
    final c = _cos[e.companyKey!]?.c;
    return c == null ? null : _rp(c);
  }

  // ═══════════════ الأفعال ═══════════════

  Future<void> _openFilters() async {
    final f = _f!;
    final v = await showModalBottomSheet<RpFilterValue>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => RpFilterSheet(
        subtitle: tl('ديون المدراء · {0}', [f.range.name]),
        initial: f,
        now: _now,
        people: const [],
        showPeople: false,
        showCompare: false,
        presets: const [RpPreset.all, ...RpRange.presets],
        companies: _merged ? [for (final c in _countable) _rp(c, selected: false)] : null,
        types: [for (final e in ManagerDebtsView.kindKeys.entries) (e.key, ManagerDebtsView.kindLabel(e.value))],
      ),
    );
    if (v != null && mounted) _apply(v);
  }

  void _toggleCompany(RpCompany c) {
    final all = [for (final x in _countable) x.key];
    final picked = _f!.companies.isEmpty ? {...all} : {..._f!.companies};
    if (picked.contains(c.key)) {
      if (picked.length == 1) return;
      picked.remove(c.key);
    } else {
      picked.add(c.key);
    }
    _apply(_f!.copyWith(companies: picked.length == all.length ? const {} : picked));
  }

  List<RpChip> _chips() {
    final f = _f!;
    return [
      if (f.types.isNotEmpty)
        RpChip(tl('النوع: {0}', [[for (final t in f.types) ManagerDebtsView.kindLabel(ManagerDebtsView.kindKeys[t] ?? MgrKind.other)].join(tl('، '))]),
            onRemove: () => _apply(f.copyWith(types: const []))),
    ];
  }

  List<String> get _tabs => [if (_merged) 'الشركة', 'المدير', 'النوع', 'اليوم', 'عمر الدين'];

  static const _ageTab = 'عمر الدين';

  /// «عمر الدين» (بند المقترح): المتبقّي من «ديون أخرى» حسب تاريخها — بحث المدير يحصره؛ دين الساس بلا تاريخٍ فلا يدخل.
  List<RpShare> _ages() {
    final q = _q.trim().toLowerCase();
    final open = [
      for (final co in _inc)
        for (final d in co.data!.debts)
          if (d.remainingAmount > 0 && (q.isEmpty || (d.debtorAdminUsername ?? '').toLowerCase().contains(q))) d,
    ];
    return DebtAge.shares(open, at: (d) => d.debtDate, amount: (d) => d.remainingAmount, now: _now);
  }

  List<RpShare> _breakdown(List<MgrEvent> events) {
    final tab = _tabs[_tab.clamp(0, _tabs.length - 1)];
    return switch (tab) {
      'الشركة' => ManagerDebtsView.shares(events, (e) => _coOf(e)?.name ?? '—', companyOf: _coOf),
      'المدير' => ManagerDebtsView.shares(events, (e) => e.managerName, companyOf: _merged ? _coOf : null),
      'النوع' => ManagerDebtsView.shares(events, (e) => e.meta.label),
      _ageTab => _ages(),
      _ => ManagerDebtsView.shares(events, (e) => iqDateOf(e.date.toLocal())),
    };
  }

  // ═══════════════ التصدير ═══════════════

  bool get _busy => _cos.isEmpty || _cos.values.any((c) => c.loading);


  /// «رتّب حسب»: نقرة حقل — يرتّب أو يقلب، ويرجع لأوّل الصفحة، ويُحفظ للتقرير.
  void _pickSort(String key) {
    for (final f in _rowFields) {
      if (f.key != key) continue;
      final next = nextOrder(_rowSort, f);
      setState(() {
        _rowSort = next;
        _visible = _page;
      });
      unawaited(OrderPrefs.save(OrderPrefs.rowsKey(_id), next));
      return;
    }
  }

  static Object? _rowValue(MgrEvent e, String k) => switch (k) {
        'amount' => e.amount == 0 ? null : e.amount.abs(),
        'manager' => e.managerName,
        'type' => e.meta.label,
        _ => null,
      };

  static String? _dateOf(MgrEvent e) => iqDateOf(e.date.toLocal());

  Future<void> _export(String how, {bool Function(MgrEvent)? pick, String? drill}) async {
    if (_busy) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tl('انتظر حتى تكتمل الأرقام ثمّ صدّر'))));
      return;
    }
    var events = _events();
    // الملفّ بترتيب الشاشة («رتّب حسب») — نافذة الرقم بترتيبها هي
    events = pick != null ? events.where(pick).toList() : sortList(events, _rowSort, _rowFields, _rowValue);
    // بالتسلسل: الأحدث أوّلاً ⇒ من الأقدم (rpFileOrder)
    events = rpFileOrder(events, sort: pick != null ? rpDateDesc : _rowSort);
    final rows = [
      for (final e in events)
        [
          if (_merged) MergedMode.companyOf(e.companyKey ?? '')?.name ?? '',
          e.managerName,
          e.manager.username,
          stampAr(e.date.toLocal()),
          // «شحن نقدي · ماستر» (٢٧ نوفمبر): الملفّ كالسطر
          ManagerDebtsView.labelOf(e),
          e.amount == 0 ? '' : '${e.amount.abs().round()}',
          e.meta.debit ? '-' : '+',
          switch (e.movement.source) {
            MovementSource.sas4 => tl('الساس'),
            MovementSource.earthlink => tl('ايرث لنك'),
            MovementSource.manual => tl('يدوي'),
            null => '',
          },
          (e.movement.note ?? '').trim(),
        ],
    ];
    final columns = [
      if (_merged) tl('الشركة'),
      tl('المدير'),
      tl('اسم المستخدم'),
      tl('التاريخ'),
      tl('الحركة'),
      tl('المبلغ'),
      tl('الاتجاه'),
      tl('المصدر'),
      tl('الملاحظة'),
    ];
    final f = _f!;
    final details = [
      if (_merged) tl('الشركات: {0}', [[for (final co in _inc) co.c?.name ?? ''].where((n) => n.isNotEmpty).join(tl('، '))]),
      for (final c in _chips()) c.label,
      if (drill != null) tl('الحركات: {0}', [drill]),
      if (_q.trim().isNotEmpty) tl('المدير: «{0}»', [_q.trim()]),
      if (pick == null && _rowSort != rpDateDesc) orderLine(_rowFields, _rowSort) ?? '',
      tl('إيرادات مستحصَلة: {0}'
          '{1}', [ManagerDebtsView.money(ManagerDebtsView.incomingOf(events)), (ManagerDebtsView.incomingSplit(events) ?? '').isEmpty ? '' : ' (${ManagerDebtsView.incomingSplit(events)})']),
      tl('المتبقّي: SAS {0} · أخرى {1} · الإجمالي {2}', [_hasSas ? ManagerDebtsView.money(_sas) : '—', ManagerDebtsView.money(_custom), ManagerDebtsView.money(_sas + _custom)]),
      if (_someNoSas) _hasSas ? tl('SAS بلا ايرث لنك — {0}', [_noSasNote]) : _noSasNote,
      tl('عدد الحركات: {0}', [rows.length]),
      for (final w in _warnings) tl('ناقص: {0}', [w]),
    ];
    final title = 'reports.manager_debts'.tr();
    final subtitle = '${f.range.name} · ${f.range.rangeText}';
    final weights = [if (_merged) 1.2, 1.4, 1.2, 1.2, 1.5, 1.0, 0.6, 0.7, 2.0];
    switch (how) {
      case 'pdf':
        return ReportExportActions.pdf(context,
            title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, columnWeights: weights, fileNameBase: 'manager_debts');
      case 'excel':
        return ReportExportActions.csv(context,
            title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, fileNameBase: 'manager_debts');
      default:
        return ReportExportActions.sharePdf(context,
            title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, columnWeights: weights, fileNameBase: 'manager_debts');
    }
  }

  void _drillIncoming(RpKpi k, List<MgrEvent> events) {
    final rows = events.where((e) => e.incoming).toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) {
        var q = '';
      // بحثٌ داخل حركات الرقم (المالك ٢٢ نوفمبر: «أضف إمكانيّة بحث هنا») — يحصر القائمة والتصدير، ورأس الملفّ يسمّيه
        return StatefulBuilder(builder: (ctx, setLocal) {
          final s = q.trim();
          final shown = s.isEmpty ? rows : ManagerDebtsView.filter(rows, const [], s);
          return RpDrillSheet(
            kpi: k,
            scope: _f!.range.name,
            chips: _chips(),
            rows: RpRowsCard(
              query: q,
              total: shown.length,
              days: ManagerDebtsView.days(shown, companyOf: _merged ? _coOf : null, limit: 80),
              more: shown.length > 80 ? tl('الأولى 80 — كلّها بالتصدير') : null,
              searchHint: tl('ابحث باسم المدير أو يوزره'),
              onSearch: (x) => setLocal(() => q = x),
              empty: s.isEmpty ? null : tl('لا مدير يطابق «{0}»', [s]),
            ),
            onExport: () => _export('share',
                pick: s.isEmpty ? (e) => e.incoming : (e) => e.incoming && ManagerDebtsView.filter([e], const [], s).isNotEmpty,
                drill: s.isEmpty ? k.label : tl('{0} — بحث «{1}»', [k.label, s])),
          );
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ReportPermissionGate(
      permission: _perm,
      title: 'reports.manager_debts'.tr(),
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(_merged ? tl('ديون المدراء · كل الشركات') : 'reports.manager_debts'.tr(),
                style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
            iconTheme: IconThemeData(color: AppColors.textHi),
          ),
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            color: AppColors.brand,
            child: _f == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge), children: _parts()),
          ),
        ),
      ),
    );
  }

  List<Widget> _parts() {
    final f = _f!;
    // الرأس بسطرٍ واحد (المالك ٢٢ نوفمبر): الفترة و«الفلاتر»، وشاراتها تحته
    final parts = <Widget>[
      RpHeader(
        period: RpPeriod(name: f.range.name, range: f.range.rangeText),
        onPeriod: _openFilters,
        chips: _chips(),
        onFilters: _openFilters,
        onClear: () => _apply(f.cleared()),
      ),
    ];
    if (_merged) {
      final picked = {for (final c in _picked) c.key};
      parts.add(RpCompanyChips(
        companies: [for (final c in _countable) _rp(c, selected: f.companies.isNotEmpty && picked.contains(c.key))],
        allSelected: f.companies.isEmpty,
        onAll: () => _apply(f.copyWith(companies: const {})),
        onToggle: _toggleCompany,
      ));
    }
    if (_merged) {
      parts.add(_companyTable());
      final none = [
        for (final co in _cos.values)
          if (co.c != null && !co.loading && (_isNoSub(co.reason) || co.data?.noSubAdmins == true)) '«${co.c!.name}»',
      ];
      if (none.isNotEmpty) {
        parts.add(Text(tl('بلا مدراء فرعيّين: {0}', [none.join(tl('، '))]), style: AppType.micro(color: AppColors.textLow)));
      }
    }
    if (_busy && _inc.isEmpty) {
      parts.add(const Padding(padding: EdgeInsets.symmetric(vertical: Sp.huge), child: Center(child: CircularProgressIndicator())));
      return _gapped(parts);
    }
    if (_inc.isEmpty) {
      final single = _cos[_open];
      final reason = single != null
          ? (single.data?.noSubAdmins == true ? _noSubAdmins : (single.reason ?? tl('تعذّر جلب ديون المدراء الآن')))
          : (_cos.values.any((c) => c.reason != null && !_isNoSub(c.reason))
              ? tl('تعذّر جلب ديون المدراء الآن')
              : mergedWord(tl('لا مدراء فرعيّين في شركاتك'), tl('لا مدراء فرعيّين في صفحاتك')));
      parts.add(RpCard(
        child: Column(children: [
          Icon(LucideIcons.userCog300, size: 28, color: AppColors.textLow),
          const SizedBox(height: Sp.sm),
          Text(reason, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
          if (!_isNoSub(reason)) ...[
            const SizedBox(height: Sp.md),
            OutlinedButton.icon(onPressed: _load, icon: const Icon(LucideIcons.refreshCw300, size: 16), label: Text('common.retry'.tr())),
          ],
        ]),
      ));
      return _gapped(parts);
    }
    final events = _events();
    final incoming = ManagerDebtsView.incomingOf(events);
    final hero = RpKpi(id: 'incoming', label: tl('إيرادات مستحصَلة'), value: incoming, icon: LucideIcons.trendingUp300, tone: RpTone.money);
    parts.add(RpHeroKpi(
      kpi: hero,
      compareWith: '',
      spark: const [],
      // «كاش X • ماستر Y» أوّلاً حين فيها حوالة (٢٧ نوفمبر — الجدول المعتمد)
      note: [
        if (ManagerDebtsView.incomingSplit(events) case final split?) tl('منه {0}', [split]),
        _hasSas ? tl('شحن نقدي + تسديد ديون (SAS + أخرى) — تتبع كلّ الفلاتر') : tl('شحن نقدي + تسديد ديون أخرى — تتبع كلّ الفلاتر'),
      ].join(' — '),
      notes: _warnings,
      onTap: () => _drillIncoming(hero, events),
    ));
    final total = _sas + _custom;
    parts.add(RpKpiGrid(compareWith: '', kpis: [
      RpKpi(
        id: 'sas',
        label: tl('متبقّي SAS'),
        value: _sas,
        display: _hasSas ? null : '—',
        hint: !_someNoSas ? null : (_hasSas ? tl('بلا ايرث لنك — لا تعطي أرصدة التوابع') : _noSasNote),
        icon: LucideIcons.server300,
        tone: RpTone.debt,
        upIsGood: false,
      ),
      RpKpi(id: 'custom', label: tl('متبقّي أخرى'), value: _custom, icon: LucideIcons.receipt300, tone: RpTone.debt, upIsGood: false),
      RpKpi(id: 'total', label: tl('إجمالي المتبقّي'), value: total, icon: LucideIcons.wallet300, tone: total > 0 ? RpTone.loss : RpTone.money, upIsGood: false),
      RpKpi(id: 'debtors', label: tl('المدينون'), value: _debtors, unit: tl('مدين'), isCount: true, icon: LucideIcons.userCog300, tone: RpTone.info),
    ]));
    final shares = _breakdown(events);
    final cap = _tabAll ? shares.length : 6;
    final age = _tabs[_tab.clamp(0, _tabs.length - 1)] == _ageTab;
    parts.add(RpBreakdownCard(
      fold: _fold('breakdown'),
      tabs: _tabs,
      selected: _tab.clamp(0, _tabs.length - 1),
      tone: age ? RpTone.debt : RpTone.money,
      unit: age ? tl('دين') : tl('حركة'),
      empty: age ? tl('لا ديون أخرى متبقّية') : tl('لا حركات بهذه الفترة'),
      shares: shares.take(cap).toList(),
      onTab: (i) => setState(() {
        _tab = i;
        _tabAll = false;
      }),
      note: age
          ? tl('المتبقّي من «ديون أخرى» حسب تاريخها — دين الساس بلا تاريخٍ فلا يدخل')
          : tl('المبلغ: ما استُحصل؛ والنسبة: من عدد الحركات'),
      more: shares.length > cap ? tl('عرض الكلّ ({0})', [shares.length]) : null,
      onMore: () => setState(() => _tabAll = true),
    ));
    final ordered = sortList(events, _rowSort, _rowFields, _rowValue);
    parts.add(RpRowsCard(
      fold: _fold('rows'),
      query: _q,
      total: events.length,
      // بالتاريخ يوماً بيوم كما كانت؛ وبغيره قائمةٌ واحدة وتاريخ كلّ سطرٍ عليه
      days: _rowSort.key == 'date'
          ? ManagerDebtsView.days(ordered, companyOf: _merged ? _coOf : null, limit: _visible)
          : rpFlat(ordered, _visible, (e) => ManagerDebtsView.row(e, company: _merged ? _coOf(e) : null), _dateOf),
      sort: RpRowsSort(fields: _rowFields, value: _rowSort, onPick: _pickSort),
      more: events.length > _visible ? tl('عرض المزيد ({0})', [events.length - _visible]) : null,
      onMore: () => setState(() => _visible += _page),
      onSearch: (q) => setState(() {
        _q = q;
        _visible = _page;
      }),
      searchHint: tl('ابحث باسم المدير أو يوزره'),
      note: _q.trim().isEmpty ? null : tl('البحث يحصر المدراء — والمتبقّي والمدينون أعلاه معهم'),
      empty: _q.trim().isEmpty ? tl('لا حركات بهذه الفترة') : tl('لا مدير يطابق «{0}»', [_q.trim()]),
    ));
    parts.add(RpExportBar(onPdf: () => _export('pdf'), onExcel: () => _export('excel'), onShare: () => _export('share')));
    return _gapped(parts);
  }

  List<Widget> _gapped(List<Widget> parts) => [
        for (var i = 0; i < parts.length; i++) ...[if (i > 0) const SizedBox(height: Sp.md), parts[i]],
      ];

  Widget _companyTable() {
    final lines = <RpCompanyLine>[];
    final outside = <String>[];
    for (final co in _cos.values) {
      final c = co.c;
      if (c == null) continue;
      if (co.loading) {
        lines.add(RpCompanyLine(company: _rp(c), state: RpCompanyState.loading));
        outside.add(tl('{0} (تُقرأ)', [c.name]));
      } else if (_isNoSub(co.reason) || co.data?.noSubAdmins == true) {
        continue; // بلا مدراء فرعيّين — لا سطر ولا «تعذّرت»
      } else if (!co.included) {
        lines.add(RpCompanyLine(company: _rp(c, note: co.reason), state: RpCompanyState.failed));
        outside.add('${c.name} (${co.reason ?? 'تعذّرت'})');
      } else {
        // ايرث لنك: «—» في عمود SAS (لا تعطي أرصدة التوابع) لا صفر، والإجمالي «أخرى» وحدها
        final sas = co.data!.sasDebt ? ManagerDebtsView.sasOf(co.data!.managers, _q) : null;
        final custom = ManagerDebtsView.customOf(co.data!.summary, _q);
        lines.add(RpCompanyLine(company: _rp(c, note: sas == null ? _noSasNote : null), a: sas, b: custom, c: (sas ?? 0) + custom));
      }
    }
    final inc = [for (final l in lines) if (l.state == RpCompanyState.ok) l];
    final sasLines = [for (final l in inc) if (l.a != null) l];
    return RpCompanyTable(
      fold: _fold('companies'),
      heads: [tl('متبقّي SAS'), tl('متبقّي أخرى'), tl('الإجمالي')],
      lines: lines,
      total: [
        sasLines.isEmpty && inc.isNotEmpty ? null : sasLines.fold<num>(0, (a, l) => a + (l.a ?? 0)),
        inc.fold<num>(0, (a, l) => a + (l.b ?? 0)),
        inc.fold<num>(0, (a, l) => a + (l.c ?? 0)),
      ],
      outside: outside.isEmpty ? null : tl('خارج المجموع الآن: {0}', [outside.join(' · ')]),
      onTap: (c) => _apply(_f!.copyWith(companies: {c.key})),
      onRetry: (c) => _retry(c.key),
    );
  }
}
