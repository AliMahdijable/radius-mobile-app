import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/manager_debts_api.dart';
import '../../api/manager_movements_api.dart';
import '../../api/managers_api.dart';
import '../../api/merged_dashboard_api.dart';
import '../../models/merged_company.dart';
import '../../services/merged_manager_debts.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_report_loader.dart';
import '../../widgets/company_tag.dart';
import '../../widgets/merged_breakdown.dart';
import '../../core/util/ar_date.dart';
import '../../core/util/format.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/widgets/app_date_picker.dart';
import 'widgets/date_range_chip.dart';
import 'widgets/report_export.dart';
import '../desktop/desk_widgets.dart';
import '../../widgets/merged_company_strip.dart';
import '../../services/merged_text.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// تقرير موحّد للحركات المالية على المدراء الفرعيين — timeline.
///
/// يفتح من: قوائم أخرى → التقارير → ديون المدراء
///
/// تصميم متّسق مع تقارير المشتركين: كل صف = event مستقل. يشمل:
///   • debt_created  — إضافة دين أخرى (مدين +)
///   • debt_payment  — تسديد دين أخرى (كامل / جزئي)
///   • deposit_cash  — شحن نقدي (يزيد الرصيد)
///   • deposit_loan  — شحن آجل = دين SAS (+ يزيد الدين)
///   • withdraw      — سحب رصيد
///   • sas_pay_debt  — تسديد دين SAS
///   • points        — نقاط مكافأة
///
/// فلاتر: المدير (بحث) + النوع + الحالة (للـpayments) + نطاق تاريخ.
/// Summary: إجمالي دين SAS + إجمالي المتبقّي من ديون أخرى + عدد المدينين.
/// Export: Excel + PDF.
class AllManagersDebtsScreen extends StatefulWidget {
  const AllManagersDebtsScreen({super.key});

  @override
  State<AllManagersDebtsScreen> createState() => _AllManagersDebtsScreenState();
}

enum _TypeFilter {
  all,
  depositCash,
  depositLoan,
  withdraw,
  debtCreated,
  paymentSas,
  paymentCustom,
  points,
}

class _MgrEvent {
  const _MgrEvent({
    required this.manager,
    required this.movement,
    this.isFullPayment = false,
    this.companyKey,
  });

  final Manager manager;
  final ManagerMovement movement;

  /// «كل الشركات»: شركة المدير — معرّفات المدراء الفرعيّين أرقام ساس كلّ شركة فتتكرّر بين الشركات.
  final String? companyKey;

  /// true = تسديد كامل (لآخر جزء من دين). يُحسب post-fetch من الملاحظات.
  final bool isFullPayment;

  DateTime get date => movement.eventAt;
  double get amount => movement.amount.toDouble();

  /// يطابق الـfilter المنطقي.
  _TypeFilter get typeFilter {
    switch (movement.rowType) {
      case 'debt_created':
        return _TypeFilter.debtCreated;
      case 'debt_payment':
        return _TypeFilter.paymentCustom;
    }
    switch (movement.subKind) {
      case 'deposit_cash':
        return _TypeFilter.depositCash;
      case 'deposit_loan':
        return _TypeFilter.depositLoan;
      case 'withdraw':
        return _TypeFilter.withdraw;
      case 'sas_pay_debt':
        return _TypeFilter.paymentSas;
      case 'points':
        return _TypeFilter.points;
      default:
        return _TypeFilter.all;
    }
  }

  ({String label, IconData icon, Color color, bool debit}) get meta {
    // debt_created — أحمر (سالب على المدير، يزيد دينه)
    if (movement.rowType == 'debt_created') {
      return (
        label: tl('إضافة دين أخرى'),
        icon: LucideIcons.receipt300,
        color: AppColors.error,
        debit: true,
      );
    }
    // debt_payment — أخضر
    if (movement.rowType == 'debt_payment') {
      return (
        label:
            isFullPayment ? tl('تسديد كامل — دين أخرى') : tl('تسديد جزئي — دين أخرى'),
        icon: LucideIcons.banknote300,
        color: AppColors.success,
        debit: false,
      );
    }
    switch (movement.subKind) {
      case 'deposit_cash':
        return (
          label: tl('شحن نقدي'),
          icon: LucideIcons.plus300,
          color: AppColors.success,
          debit: false,
        );
      case 'deposit_loan':
        return (
          label: tl('شحن آجل — دين SAS'),
          icon: LucideIcons.plus300,
          color: AppColors.warning,
          debit: true,
        );
      case 'withdraw':
        return (
          label: tl('سحب رصيد'),
          icon: LucideIcons.circleMinus300,
          color: AppColors.error,
          debit: true,
        );
      case 'sas_pay_debt':
        return (
          label: tl('تسديد دين SAS'),
          icon: LucideIcons.banknote300,
          color: AppColors.success,
          debit: false,
        );
      case 'points':
        return (
          label: tl('نقاط مكافأة'),
          icon: LucideIcons.star300,
          color: AppColors.brandAccent,
          debit: false,
        );
      default:
        return (
          label: movement.arabicLabel,
          icon: LucideIcons.activity300,
          color: AppColors.textMid,
          debit: false,
        );
    }
  }
}

/// ما يُعرض لشركة: الوضع العاديّ = المفتوحة (key null)، و«كل الشركات» = كلّ شركةٍ قُرئت بمدرائها.
typedef _View = ({String? key, List<Manager> managers, ManagerDebtsSummary? summary, List<_MgrEvent> events});

String get _noSubAdmins => tl('بلا مدراء فرعيّين');

class _AllManagersDebtsScreenState extends State<AllManagersDebtsScreen> {
  List<Manager> _managers = const [];
  List<_MgrEvent> _events = const [];
  ManagerDebtsSummary? _summary;
  bool _loading = true;

  /// الشركة المفتوحة كما قُرئت (للسقوف وأسباب النقص)، وسبب تعذّرها.
  CompanyManagerDebts? _single;
  String? _singleError;

  // ── «كل الشركات» (٨ نوفمبر — المالك: «نعم لازم نسوي كلشي»): الشاشة نفسها وشريط الشركات أعلاها، والأرقام مجموع الشركات
  // التي قُرئت — المتعذّرة تُسمّى ولا تُجمع، ودين مديرٍ لم يُقرأ يُسمّى ولا يُعدّ صفراً. كلّ حركةٍ بشارة شركتها، و«حسب
  // الشركة» تحت الملخّص؛ الضغط على شركة يعرضها وحدها. التسديد والإضافة تبقى من «المدراء» للشركة المفتوحة.
  bool get _mergedOn => MergedMode.active.value;
  MergedReport<_MgrEvent>? _merged;
  Map<String, CompanyManagerDebts> _mergedData = const {};
  int _gen = 0;

  CompanyManagerDebts? _dataOf(String key) => _mergedData[MergedDashboardApi.canonicalKey(key)];

  _TypeFilter _typeFilter = _TypeFilter.all;
  String _managerFilter = '';
  DateTime? _dateFrom;
  DateTime? _dateTo;

  final _managerSearchCtrl = TextEditingController();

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
    _managerSearchCtrl.dispose();
    super.dispose();
  }

  void _onMergedMode() {
    if (!mounted) return;
    _merged = null;
    _mergedData = const {};
    _load();
  }

  void _onMergedFocus() {
    if (mounted && _mergedOn) setState(() {});
  }

  /// حركات المدراء ⇒ أحداث التقرير بالفترة (والتسديد الكامل من الديون الأخرى) — للمفتوحة وحدها ولكلّ شركةٍ في الوضع.
  List<_MgrEvent> _eventsOf(
    List<({Manager manager, List<ManagerMovement> rows})> moves,
    List<ManagerDebt> debts, {
    String? companyKey,
  }) {
    // اربط الديون بالـid — عشان نميّز "تسديد كامل" من "جزئي": remainingAmount == 0 → تسديد كامل.
    final debtsById = {for (final d in debts) d.id: d};
    // التاريخ client-side لأن movements API ما تدعم from/to حالياً.
    final events = <_MgrEvent>[];
    for (final m in moves) {
      for (final mv in m.rows) {
        if (_dateFrom != null && mv.eventAt.isBefore(_dateFrom!)) continue;
        if (_dateTo != null &&
            mv.eventAt.isAfter(_dateTo!.add(const Duration(days: 1)))) {
          continue;
        }
        bool full = false;
        if (mv.rowType == 'debt_payment') {
          final id = mv.debtId ?? mv.relatedDebtId;
          if (id != null) {
            final d = debtsById[id];
            if (d != null && d.remainingAmount == 0) full = true;
          }
        }
        events.add(_MgrEvent(
          manager: m.manager,
          movement: mv,
          isFullPayment: full,
          companyKey: companyKey,
        ));
      }
    }
    events.sort((a, b) => b.date.compareTo(a.date));
    return events;
  }

  /// ملاحظة الشركة في الشريط: ما لم يُقرأ كاملاً منها.
  String? _companyNote(CompanyManagerDebts d) {
    final parts = <String>[
      if (d.managersTotal > d.managers.length)
        tl('أوّل {0} مدير من {1}', [d.managers.length, d.managersTotal]),
      if (d.managers.length > kManagerMovementsCap)
        tl('حركات أوّل {0} مديراً', [kManagerMovementsCap]),
      if (d.movementsFailed > 0) tl('حركات {0} مدير لم تُقرأ', [d.movementsFailed]),
      if (d.movementsCapped > 0) tl('حركات {0} مدير بلغت {1} — أقدمها قد تنقص', [d.movementsCapped, kManagerMovementsLimit]),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() => _loading = true);
    if (_mergedOn) {
      // كلّ شركة ساس بطلباتٍ موجَّهة لها (اثنتين اثنتين) — ايرث لنك والوطني والمُضافة بلا مدراء فرعيّين
      final from = _dateFrom == null ? null : _fmtDate(_dateFrom!);
      final to = _dateTo == null ? null : _fmtDate(_dateTo!);
      final data = <String, CompanyManagerDebts>{};
      final m = await loadMergedReport<_MgrEvent>(
        perms: const ['reports.manager_debts'],
        supports: (c) => c.provider == MergedProvider.sas4,
        fetch: (c) async {
          final r = await loadCompanyManagerDebts(from: from, to: to);
          final d = r.data;
          if (d == null) {
            return (ok: false, rows: const <_MgrEvent>[], error: r.error, note: null);
          }
          data[c.key] = d;
          return (
            ok: true,
            rows: _eventsOf(d.movements, d.debts, companyKey: c.key),
            error: null,
            note: _companyNote(d),
          );
        },
      );
      if (!mounted || gen != _gen || !_mergedOn) return;
      setState(() {
        _merged = m;
        _mergedData = data;
        _loading = false;
      });
      return;
    }
    // الشركة المفتوحة بالمحمّل نفسه الذي يقرأ كلّ شركةٍ في «كل الشركات» (٢٢ نوفمبر): المدراء والملخّص والديون، ثمّ حركات أوّل
    // [kManagerMovementsCap] مديراً بأقصى ما يعطيه الخادم — كانت أوّل 60 مديراً بآخر 100 حركة فيغيب الباقي عن التقرير وتصديره بصمت.
    // قراءةٌ أساسيّة تتعذّر ⇒ «تعذّر» لا أصفار. للمفتوحة صراحةً (لا لقسم «المدراء» ظاهرٍ لشركةٍ أخرى ببادئاته).
    final r = await CompanyRoute.runOpen(() => loadCompanyManagerDebts(
          from: _dateFrom == null ? null : _fmtDate(_dateFrom!),
          to: _dateTo == null ? null : _fmtDate(_dateTo!),
        ));
    if (!mounted || gen != _gen || _mergedOn) return;
    final d = r.data;
    setState(() {
      _merged = null;
      _mergedData = const {};
      _single = d;
      _singleError = d == null ? (r.error ?? tl('تعذّر جلب ديون المدراء الآن')) : null;
      _managers = d?.managers ?? const [];
      _events = d == null ? const [] : _eventsOf(d.movements, d.debts);
      _summary = d?.summary;
      _loading = false;
    });
  }

  /// رأس الملفّ (المالك ٢٢ نوفمبر: «يطلع على حسب الفلاتر»): الفترة، النوع، بحث المدير، الشركات، وما لم يُقرأ كاملاً.
  List<String> _exportDetails(int count) {
    final labels = {
      _TypeFilter.depositCash: tl('شحن نقدي'),
      _TypeFilter.depositLoan: tl('شحن آجل'),
      _TypeFilter.debtCreated: tl('إضافة دين'),
      _TypeFilter.paymentSas: tl('تسديد SAS'),
      _TypeFilter.paymentCustom: tl('تسديد أخرى'),
      _TypeFilter.withdraw: tl('سحب'),
      _TypeFilter.points: tl('نقاط'),
    };
    final m = _mergedOn ? _merged : null;
    return [
      if (m != null)
        tl('الشركات: {0}', [[for (final v in _views) if (v.key != null) MergedMode.companyOf(v.key!)?.name ?? ''].where((n) => n.isNotEmpty).join(tl('، '))]),
      if (_typeFilter != _TypeFilter.all) tl('النوع: {0}', [labels[_typeFilter]]),
      if (_managerFilter.trim().isNotEmpty) tl('المدير: «{0}»', [_managerFilter.trim()]),
      tl('عدد الحركات: {0}', [count]),
      for (final w in _summaryWarnings) tl('ناقص: {0}', [w]),
      if (m != null)
        for (final v in _views)
          if (v.key != null && _dataOf(v.key!) != null && _companyNote(_dataOf(v.key!)!) != null)
            tl('ناقص («{0}»): {1}', [MergedMode.companyOf(v.key!)?.name ?? '', _companyNote(_dataOf(v.key!)!)]),
    ];
  }

  // ─── filtered view ─────────────────────────

  /// الشركات المعروضة: الوضع العاديّ = المفتوحة؛ «كل الشركات» = كلّ شركةٍ قُرئت بمدراء فرعيّين، أو المختارة وحدها.
  List<_View> get _views {
    final m = _mergedOn ? _merged : null;
    if (m == null) {
      return [(key: null, managers: _managers, summary: _summary, events: _events)];
    }
    final focus = MergedMode.focused;
    final parts = focus == null ? m.parts : [if (m.partOf(focus.key) case final p?) p];
    return [
      for (final p in parts)
        if (p.ok && _dataOf(p.company.key)?.noSubAdmins == false)
          (
            key: p.company.key,
            managers: _dataOf(p.company.key)!.managers,
            summary: _dataOf(p.company.key)!.summary,
            events: p.rows!,
          ),
    ];
  }

  /// «الكل» في الوضع: أكثر من شركةٍ معاً — كلّ حركةٍ بشارة شركتها.
  bool get _mergedAll => _mergedOn && _merged != null && MergedMode.focused == null;

  List<_MgrEvent> get _visible {
    final views = _views;
    final all = [for (final v in views) ...v.events];
    if (views.length > 1) all.sort((a, b) => b.date.compareTo(a.date));
    return _filterEvents(all);
  }

  List<_MgrEvent> _filterEvents(List<_MgrEvent> events) {
    final q = _managerFilter.trim().toLowerCase();
    return events.where((e) {
      if (_typeFilter != _TypeFilter.all && e.typeFilter != _typeFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final u = e.manager.username.toLowerCase();
        final n = e.manager.fullName.toLowerCase();
        if (!u.contains(q) && !n.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  // ─── totals (reactive to filters) ─────────────

  /// المدراء المطابقون لبحث اسم المدير — يُستعملون لـSAS totals + عدد
  /// المدينين. لا يتأثر بفلتر النوع/التاريخ (SAS current state).
  List<Manager> _filteredOf(_View v) {
    final q = _managerFilter.trim().toLowerCase();
    if (q.isEmpty) return v.managers;
    return v.managers
        .where((m) =>
            m.username.toLowerCase().contains(q) ||
            m.fullName.toLowerCase().contains(q))
        .toList();
  }

  // دين مديرٍ لم يُقرأ صفرٌ في الحقل — لا يدخل المجموع، ويُسمّى تحته (_summaryWarnings)
  double _sasOf(_View v) => _filteredOf(v)
      .where((m) => !m.debtUnavailable)
      .fold<double>(0, (acc, m) => acc + m.totalDebt);

  double _customOf(_View v) {
    final s = v.summary;
    if (s == null) return 0;
    final q = _managerFilter.trim().toLowerCase();
    if (q.isEmpty) return s.totals.totalRemaining;
    return s.perDebtor
        .where((d) => (d.debtorAdminUsername ?? '').toLowerCase().contains(q))
        .fold<double>(0, (acc, d) => acc + d.totalRemaining);
  }

  double get _totalSasDebt =>
      _views.fold<double>(0, (acc, v) => acc + _sasOf(v));

  double get _totalCustomRemaining =>
      _views.fold<double>(0, (acc, v) => acc + _customOf(v));

  double get _grandRemaining => _totalSasDebt + _totalCustomRemaining;

  /// تحت الملخّص: ما لم يدخل المجموع — شركةٌ تعذّرت ودين مديرٍ لم يُقرأ — كلٌّ باسمه.
  List<String> get _summaryWarnings {
    final out = <String>[];
    final m = _mergedOn ? _merged : null;
    if (m != null && MergedMode.focused == null) {
      final failed = [
        for (final p in m.parts)
          if (!p.ok && !p.unsupported) '«${p.company.name}»',
      ];
      if (failed.isNotEmpty) {
        out.add('merged.not_in_sum'.trm(args: [failed.join(tl('، '))]));
      }
    }
    // الشركة المفتوحة: ما لم يُقرأ كاملاً منها (مدراء بعد السقف، حركاتٌ تعذّرت أو بلغت سقف الخادم) — باسمه
    if (!_mergedOn && _single != null) {
      if (_companyNote(_single!) case final n?) out.add(tl('لم يُقرأ كاملاً: {0}', [n]));
    }
    for (final v in _views) {
      final n = _filteredOf(v).where((x) => x.debtUnavailable).length;
      if (n == 0) continue;
      final name = v.key == null ? null : MergedMode.companyOf(v.key!)?.name;
      final text = tl('دين {0} مدير لم يُقرأ من الساس — خارج «متبقّي SAS»', [n]);
      out.add(name == null ? text : '«$name»: $text');
    }
    return out;
  }

  /// إيرادات مستحصَلة من المدراء (من _visible events — تتأثر بكل الفلاتر:
  /// نوع/تاريخ/بحث مدير):
  ///   • شحن نقدي (deposit_cash) = المدير دفع لنا نقداً
  ///   • تسديد دين SAS (sas_pay_debt) = المدير سدّد دين
  ///   • تسديد دين أخرى (debt_payment) = المدير سدّد دين أخرى
  /// النقاط و deposit_loan (رصيد آجل = دين، ليس إيراد) و withdraw
  /// (نحن ندفع للمدير) لا تُحسب.
  double get _totalIncoming => _incomingOf(_visible);

  double _incomingOf(List<_MgrEvent> events) {
    double sum = 0;
    for (final e in events) {
      final sk = e.movement.subKind;
      if (sk == 'deposit_cash' || sk == 'sas_pay_debt') {
        sum += e.amount;
      } else if (e.movement.rowType == 'debt_payment') {
        sum += e.amount;
      }
    }
    return sum;
  }

  // المدين بشركته — معرّف المدير الفرعيّ رقمٌ في ساس شركته وحده
  int get _debtorsCount =>
      _views.fold<int>(0, (acc, v) => acc + _debtorsOf(v).length);

  Set<int> _debtorsOf(_View v) {
    final ids = <int>{};
    for (final m in _filteredOf(v)) {
      if (m.totalDebt > 0 && !m.debtUnavailable) ids.add(m.id);
    }
    final s = v.summary;
    if (s != null) {
      final q = _managerFilter.trim().toLowerCase();
      for (final row in s.perDebtor) {
        if (row.totalRemaining <= 0) continue;
        if (q.isNotEmpty &&
            !(row.debtorAdminUsername ?? '').toLowerCase().contains(q)) {
          continue;
        }
        ids.add(row.debtorAdminId);
      }
    }
    return ids;
  }

  // ─── «كل الشركات» ──────────────────────────

  String? _mergedNote(MergedReport<_MgrEvent> m) => m.noteFor(
        MergedMode.focused?.key,
        unsupportedText: _noSubAdmins,
        missingText: 'merged.missing'
            .trm(args: [m.missing.map((c) => c.name).join(tl('، '))]),
        nameUnsupported: false,
      );

  /// «حسب الشركة»: متبقّي كلّ شركة (بالبحث نفسه) ومدينوها وحركاتها، والمتعذّرة بسببها.
  List<MergedBreakdownRow> _breakdown(MergedReport<_MgrEvent> m) => [
        for (final p in m.parts)
          if (!p.ok && !p.unsupported)
            (
              key: p.company.key,
              value: null,
              sub: null,
              reason: p.error ?? tl('تعذّر جلب ديون مدرائها الآن'),
            )
          else if (p.ok && _dataOf(p.company.key)?.noSubAdmins == false)
            (() {
              final d = _dataOf(p.company.key)!;
              final v = (key: p.company.key, managers: d.managers, summary: d.summary, events: p.rows!);
              final unread = _filteredOf(v).where((x) => x.debtUnavailable).length;
              return (
                key: p.company.key,
                value: '$kCurrencyCode ${formatIQD((_sasOf(v) + _customOf(v)).round())}',
                sub: [
                  tl('{0} مدين', [_debtorsOf(v).length]),
                  tl('{0} حركة', [_filterEvents(v.events).length]),
                  if (unread > 0) tl('دين {0} لم يُقرأ', [unread]),
                ].join(' · '),
                reason: null,
              );
            })(),
      ];

  /// لا أرقام لعرضها في الوضع: الكلّ تعذّر، أو المختارة تعذّرت/بلا مدراء فرعيّين — سببها لا أصفار.
  String? get _mergedEmptyReason {
    final m = _mergedOn ? _merged : null;
    if (m == null || _views.isNotEmpty) return null;
    final focus = MergedMode.focused;
    if (focus != null) {
      final p = m.partOf(focus.key);
      if (p == null) return null;
      if (p.unsupported || _dataOf(p.company.key)?.noSubAdmins == true) {
        return '«${p.company.name}» $_noSubAdmins';
      }
      return '«${p.company.name}»: ${p.error ?? 'تعذّر جلب ديون مدرائها الآن'}';
    }
    if (m.parts.any((p) => !p.ok && !p.unsupported)) return tl('تعذّر جلب ديون المدراء الآن');
    return mergedWord(tl('لا مدراء فرعيّين في شركاتك'), tl('لا مدراء فرعيّين في صفحاتك'));
  }

  // ─── actions ───────────────────────────────

  // 2026-07-14: البطاقة عرض فقط — لا فعل عند النقر. المستخدم قال:
  // "الحركات كتلك بالمدراء، ديون المدراء ما أريد النقر عليه يظهر تسديد
  // أو شي، وقف هلشي فقط تقرير هو". أي تسديد/تفاعل يجب أن يجري من:
  //   قوائم أخرى → المدراء → [المدير] → الإجراءات
  // نلغي InkWell بتمرير null لـonTap (تحت في _eventTile).

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final initial = DateTimeRange(
      start: _dateFrom ?? now.subtract(const Duration(days: 30)),
      end: _dateTo ?? now,
    );
    final picked = await showAppDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(now.year + 1),
      initialDateRange: initial,
    );
    if (picked == null) return;
    setState(() {
      _dateFrom = picked.start;
      _dateTo = picked.end;
    });
    _load();
  }

  void _clearDateRange() {
    setState(() {
      _dateFrom = null;
      _dateTo = null;
    });
    _load();
  }

  // ─── build ─────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          title: Text(
            'reports.manager_debts'.tr(),
            style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ReportExportBar(
                title: 'reports.manager_debts'.tr(),
                subtitle: _dateFrom != null && _dateTo != null
                    ? DateRange.rangeText(_dateFrom!, _dateTo!)
                    : tl('كل الفترات'),
                fileNameBase: 'manager_debts_timeline',
                details: _exportDetails(visible.length),
                columns: [
                  if (_mergedOn) 'merged.col_company'.trm(),
                  tl('المدير'),
                  tl('اسم المستخدم'),
                  tl('التاريخ'),
                  tl('الحركة'),
                  tl('المبلغ'),
                  tl('الاتجاه'),
                  tl('المصدر'),
                  tl('الملاحظة'),
                ],
                rows: visible
                    .map((e) => [
                          if (_mergedOn)
                            MergedMode.companyOf(e.companyKey ?? '')?.name ?? '',
                          e.manager.fullName.isEmpty
                              ? e.manager.username
                              : e.manager.fullName,
                          e.manager.username,
                          _fmtDateTime(e.date),
                          e.meta.label,
                          formatIQD(e.amount.abs().round()),
                          e.meta.debit ? '-' : '+',
                          e.movement.source == MovementSource.sas4
                              ? tl('الساس')
                              : (e.movement.source != null ? tl('يدوي') : ''),
                          (e.movement.note ?? '').trim(),
                        ])
                    .toList(),
                columnWeights: [
                  if (_mergedOn) 1.2,
                  1.4, 1.2, 1.2, 1.5, 1.0, 0.6, 0.7, 2.0,
                ],
              ),
            ),
            IconButton(
              tooltip: 'common.refresh'.tr(),
              icon:
                  Icon(LucideIcons.refreshCw300, size: 18, color: AppColors.textMid),
              onPressed: _loading ? null : _load,
            ),
          ],
        ),
      ),
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              color: AppColors.brand,
              onRefresh: _load,
              child: CustomScrollView(
                slivers: [
                  // «كل الشركات»: الشركات بعدد حركات كلٍّ منها، ومن لم يُقرأ ولماذا
                  if (_mergedOn && _merged != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
                        child: MergedCompanyStrip(
                          countOf: _merged!.countOf,
                          total: _merged!.total,
                          problemOf: (c) => _dataOf(c.key)?.noSubAdmins == true
                              ? _noSubAdmins
                              : _merged!.problemOf(c,
                                  failedLabel: 'merged.chip_failed'.trm(),
                                  unsupportedLabel: _noSubAdmins),
                          note: _mergedNote(_merged!),
                        ),
                      ),
                    ),
                  if (_mergedEmptyReason ?? (!_mergedOn ? _singleError : null) case final reason?)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _empty(reason: reason),
                    )
                  else ...[
                  SliverToBoxAdapter(child: _summaryCard()),
                  if (_mergedAll && _merged!.parts.where((p) => !p.unsupported).length > 1)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
                        child: MergedBreakdownCard(rows: _breakdown(_merged!)),
                      ),
                    ),
                  SliverToBoxAdapter(child: _managerSearch()),
                  SliverToBoxAdapter(child: _typeFilters()),
                  SliverToBoxAdapter(child: _dateRangeBar()),
                  if (visible.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _empty(),
                    )
                  else ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(Sp.lg, 6, Sp.lg, 4),
                        child: Row(
                          children: [
                            Icon(LucideIcons.activity300,
                                size: 13, color: AppColors.textMid),
                            const SizedBox(width: 5),
                            Text(
                              tl('{0} حركة', [visible.length]),
                              style: AppType.muted().copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding:
                          const EdgeInsets.fromLTRB(Sp.lg, 4, Sp.lg, Sp.huge),
                      sliver: SliverList.separated(
                        itemCount: visible.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, i) => _companyTagged(visible[i]),
                      ),
                    ),
                  ],
                  ],
                ],
              ),
            ),
    );
  }

  /// «الكل»: شركة الحركة فوق بطاقتها (كسجلّ النشاط).
  Widget _companyTagged(_MgrEvent e) {
    final tile = _eventTile(e);
    if (!_mergedAll || e.companyKey == null) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 2),
          child: CompanyTag(companyKey: e.companyKey!, fontSize: 11),
        ),
        tile,
      ],
    );
  }

  // ─── Summary card ──────────────────────────

  Widget _summaryCard() {
    final visibleCount = _visible.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.sm),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(R.lg),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.wallet300, size: 14, color: AppColors.brand),
              const SizedBox(width: 6),
              Text(
                tl('الملخّص'),
                style: AppType.title(color: AppColors.textHi)
                    .copyWith(fontSize: 13),
              ),
              const Spacer(),
              // 2026-07-14: الأرقام أعلى تفاعلية مع الفلاتر — نُظهر
              // الحركات المرئية + المدينين المطابقين.
              Icon(LucideIcons.activity300, size: 11, color: AppColors.textLow),
              const SizedBox(width: 3),
              Text(tl('{0} حركة', [visibleCount]),
                  style: AppType.muted().copyWith(fontSize: 10.5)),
              const SizedBox(width: 8),
              Icon(LucideIcons.userCog300, size: 11, color: AppColors.textLow),
              const SizedBox(width: 3),
              Text(tl('{0} مدين', [_debtorsCount]),
                  style: AppType.muted().copyWith(fontSize: 10.5)),
            ],
          ),
          const SizedBox(height: 10),
          // الصفّ الأوّل: إيرادات مستحصَلة (تتفاعل مع كل الفلاتر) — أهم رقم.
          _heroTile(
            label: tl('إيرادات مستحصَلة'),
            hint: tl('شحن نقدي + تسديد ديون (SAS + أخرى)'),
            value: _totalIncoming,
            color: AppColors.success,
            icon: LucideIcons.trendingUp300,
          ),
          const SizedBox(height: 8),
          // الصفّ الثاني: تفصيل المتبقّي (SAS + أخرى) + إجمالي.
          Row(
            children: [
              _statTile(
                label: tl('متبقّي SAS'),
                value: _totalSasDebt,
                color: AppColors.brandAccent,
              ),
              const SizedBox(width: 6),
              _statTile(
                label: tl('متبقّي أخرى'),
                value: _totalCustomRemaining,
                color: AppColors.brandAccent,
              ),
              const SizedBox(width: 6),
              _statTile(
                label: tl('إجمالي المتبقّي'),
                value: _grandRemaining,
                color:
                    _grandRemaining > 0 ? AppColors.error : AppColors.success,
                emphasize: true,
              ),
            ],
          ),
          // ما لم يدخل المجموع — باسمه (لا صفرٌ صامت)
          for (final w in _summaryWarnings) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(LucideIcons.triangleAlert300,
                      size: 12, color: AppColors.warning),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    w,
                    style: AppType.muted(color: AppColors.textMid)
                        .copyWith(fontSize: 11, height: 1.4),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// كارت hero بارز لأهم رقم (الإيرادات المستحصَلة).
  Widget _heroTile({
    required String label,
    required String hint,
    required double value,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [
            color.withValues(alpha: 0.14),
            color.withValues(alpha: 0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.title(color: color)
                      .copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 1),
                Text(
                  hint,
                  style: AppType.muted().copyWith(fontSize: 10.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // ⚠️ المبلغ مرنٌ ويتقلّص — كان جامداً يأخذ مقاسه أوّلاً.
          //
          // 🐛 مجموع ديون **كلّ** المدراء يبلغ سبعة إلى تسعة أرقام،
          // فيشغل ١٠٥-١٢٦ نقطةً من ٢٨٠ في البطاقة، ولا يبقى لعمود
          // التسمية والتلميح إلّا مئةٌ ونيّف — فيُقصّان.
          //
          // و`scaleDown` يجعل المبلغ يتنازل بالحجم لا بالبتر: رقمٌ
          // ماليٌّ أصغر يُقرأ، ومبتورٌ يُقرأ خطأً.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    formatIQD(value.round()),
                    style: AppType.title(color: color).copyWith(
                        fontSize: 17, fontWeight: FontWeight.w700, height: 1.1),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    kCurrencyCode,
                    style: AppType.muted(color: color)
                        .copyWith(fontSize: 10.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statTile({
    required String label,
    required double value,
    required Color color,
    bool emphasize = false,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: emphasize ? 0.1 : 0.06),
          borderRadius: BorderRadius.circular(R.sm),
          border: emphasize
              ? Border.all(color: color.withValues(alpha: 0.3))
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: AppType.muted().copyWith(fontSize: 10.5)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    formatIQD(value.round()),
                    style: AppType.title(color: color).copyWith(
                      fontSize: emphasize ? 16 : 14,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    kCurrencyCode,
                    style: AppType.muted(color: color)
                        .copyWith(fontSize: 9.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Manager search ────────────────────────

  Widget _managerSearch() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 4, Sp.lg, 4),
      child: TextField(
        controller: _managerSearchCtrl,
        onChanged: (v) => setState(() => _managerFilter = v),
        decoration: InputDecoration(
          hintText: tl('ابحث باسم المدير…'),
          hintStyle: AppType.muted().copyWith(fontSize: 12.5),
          prefixIcon:
              Icon(LucideIcons.search300, size: 15, color: AppColors.textMid),
          suffixIcon: _managerSearchCtrl.text.isEmpty
              ? null
              : IconButton(
                  icon: Icon(LucideIcons.x300, size: 14, color: AppColors.textMid),
                  onPressed: () {
                    _managerSearchCtrl.clear();
                    setState(() => _managerFilter = '');
                  },
                ),
          filled: true,
          fillColor: AppColors.surfaceInput,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.sm),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.sm),
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.sm),
            borderSide: BorderSide(color: AppColors.brand),
          ),
        ),
        style: AppType.input(color: AppColors.textHi).copyWith(fontSize: 13),
      ),
    );
  }

  // ─── Type filters ──────────────────────────

  Widget _typeFilters() {
    // 2026-07-14: فلاتر مفصّلة — شحن نقدي/آجل منفصلان، تسديد SAS/أخرى
    // منفصلان. المستخدم يقدر يفصّل الحركات بدقّة.
    final filters = <(_TypeFilter, String, Color)>[
      (_TypeFilter.all, tl('الكل'), AppColors.textMid),
      (_TypeFilter.depositCash, tl('شحن نقدي'), AppColors.success),
      (_TypeFilter.depositLoan, tl('شحن آجل'), AppColors.warning),
      (_TypeFilter.debtCreated, tl('إضافة دين'), AppColors.errorFill),
      (_TypeFilter.paymentSas, tl('تسديد SAS'), AppColors.brandAccent),
      (_TypeFilter.paymentCustom, tl('تسديد أخرى'), AppColors.brandAccent),
      (_TypeFilter.withdraw, tl('سحب'), AppColors.warning),
      (_TypeFilter.points, tl('نقاط'), AppColors.brandAccent),
    ];
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
        children: [
          for (final (k, label, color) in filters) ...[
            Center(
              child: _chip(
                active: _typeFilter == k,
                label: label,
                color: color,
                onTap: () => setState(() => _typeFilter = k),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _chip({
    required bool active,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? color.withValues(alpha: 0.12) : AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Text(
            label,
            style: AppType.button(color: active ? color : AppColors.textMid)
                .copyWith(fontSize: 12.5, height: 1.2),
          ),
        ),
      ),
    );
  }

  // ─── Date range bar ────────────────────────

  Widget _dateRangeBar() {
    final hasRange = _dateFrom != null || _dateTo != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 2, Sp.lg, 6),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _pickDateRange,
              icon: Icon(LucideIcons.calendar300,
                  size: 14, color: AppColors.textMid),
              label: Text(
                hasRange
                    ? DateRange.rangeText(_dateFrom!, _dateTo!)
                    : tl('كل الفترات'),
                style: AppType.button(color: AppColors.textHi)
                    .copyWith(fontSize: 12.5),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppColors.border),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 34),
              ),
            ),
          ),
          if (hasRange) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: tl('مسح'),
              onPressed: _clearDateRange,
              icon: Icon(LucideIcons.x300, size: 16, color: AppColors.textMid),
              style: IconButton.styleFrom(
                backgroundColor: AppColors.surfaceInput,
                minimumSize: const Size(34, 34),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ─── Empty state ───────────────────────────

  Widget _empty({String? reason}) {
    final hasAnyFilter = _managerFilter.isNotEmpty ||
        _typeFilter != _TypeFilter.all ||
        _dateFrom != null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Sp.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.receipt300, size: 56, color: AppColors.textLow),
            const SizedBox(height: 12),
            Text(
              reason ??
                  (hasAnyFilter
                      ? tl('لا توجد حركات للفلاتر المحدّدة')
                      : tl('لا توجد حركات على المدراء')),
              style: AppType.subtitle(color: AppColors.textMid),
              textAlign: TextAlign.center,
            ),
            if (reason != null) ...[
              const SizedBox(height: Sp.md),
              OutlinedButton.icon(
                onPressed: _loading ? null : _load,
                icon: const Icon(LucideIcons.refreshCw300, size: 16),
                label: Text('common.refresh'.tr()),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ─── Event tile (متّسق مع ReportLogTile) ─────

  Widget _eventTile(_MgrEvent e) {
    final meta = e.meta;
    return Look.shadowed(radius: R.md, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.md)),
      clipBehavior: Clip.antiAlias,
      // 2026-07-14: البطاقة عرض فقط (لا InkWell / onTap).
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Icon square (نفس تصميم ReportLogTile)
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: meta.color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Icon(meta.icon, color: meta.color, size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Row 1: type badge + amount
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: meta.color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(R.pill),
                        ),
                        child: Text(
                          meta.label,
                          style: AppType.microBold(color: meta.color),
                        ),
                      ),
                      const Spacer(),
                      if (e.amount != 0)
                        Text(
                          '$kCurrencyCode ${meta.debit ? '-' : '+'}${formatIQD(e.amount.abs().round())}',
                          style: AppType.bodyBold(
                              color: meta.debit
                                  ? AppColors.error
                                  : AppColors.success),
                        ),
                    ],
                  ),
                  // Row 2: الى من (manager) — أخضر برند بارز
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(LucideIcons.userCog300,
                          size: 11,
                          color: AppColors.isDark
                              ? AppColors.brandLight
                              : AppColors.brand),
                      const SizedBox(width: 4),
                      // الاسم يبتلع الباقي والمعرّف يأخذ مقاسه — نفس
                      // إصلاح `report_log_tile`، وهذا نسخةٌ منه.
                      Expanded(
                        child: Text(
                          e.manager.fullName.isEmpty
                              ? e.manager.username
                              : e.manager.fullName,
                          style: TextStyle(
                            color: AppColors.isDark
                                ? AppColors.brandLight
                                : AppColors.brand,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                            letterSpacing: -0.1,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (e.manager.fullName.isNotEmpty &&
                          e.manager.username.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            e.manager.username,
                            style: AppType.muted().copyWith(
                              fontSize: 10.5,
                              height: 1.2,
                              color: AppColors.textLow,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ],
                  ),
                  // Row 3: note (لو موجود)
                  if ((e.movement.note ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      e.movement.note!.trim(),
                      style: AppType.muted(color: AppColors.textMid)
                          .copyWith(fontSize: 11.5, height: 1.3),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  // Row 4: time + source
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(LucideIcons.clock300,
                          size: 10, color: AppColors.textLow),
                      const SizedBox(width: 3),
                      Text(
                        _fmtDateTime(e.date),
                        style: AppType.muted()
                            .copyWith(fontSize: 10.5, height: 1.2),
                      ),
                      if (e.movement.source != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceInput,
                            borderRadius: BorderRadius.circular(R.pill),
                          ),
                          child: Text(
                            e.movement.source == MovementSource.sas4
                                ? tl('الساس')
                                : tl('يدوي'),
                            style: AppType.muted().copyWith(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ));
  }

  // ─── helpers ───────────────────────────────

  String _fmtDate(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  /// «24 تشرين الأوّل · 18:05» لا «2026-10-24 18:05» (المالك ٢٤ أكتوبر).
  String _fmtDateTime(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${iqDateOf(d)} · ${two(d.hour)}:${two(d.minute)}';
  }
}
