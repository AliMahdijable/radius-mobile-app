import 'dart:async';
import 'dart:collection';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/employee_commissions_api.dart';
import '../../../api/merged_dashboard_api.dart';
import '../../../api/report_people_api.dart';
import '../../../api/reports_api.dart';
import '../../../api/activation_debt_state_api.dart';
import '../../../api/op_notes_api.dart';
import '../../../widgets/op_note_widgets.dart';
import '../../../api/transfer_pay_api.dart' show TransferPayApi, TwRowStatus;
import '../../../core/util/ar_date.dart';
import '../../../core/util/order_rules.dart';
import '../../../core/util/server_time.dart';
import '../../../models/merged_company.dart';
import '../../../services/merged_mode.dart';
import '../../../services/pay_kinds.dart';
import '../../../services/transfer_pay.dart';
import '../../../services/permissions_service.dart';
import '../../../services/provider_limits.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../widgets/report_export.dart';
import '../widgets/report_permission_gate.dart';
import '../widgets/scope_helper.dart';
import 'activations_view.dart';
import 'report_kit.dart';
import 'report_period.dart';
import 'report_prefs.dart';
import 'report_sheets.dart';
import '../../../services/employee_visibility.dart';
import '../../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التفعيلات» على الشكل الموحّد (٢٢ نوفمبر — المالك: «ادمج التفعيلات واليوميّة وانطلق»): «التفعيلات» و«التفعيلات اليوميّة»
/// تقريرٌ واحد، و«اليوم» فترةٌ فيه. من يملك «التفعيلات اليوميّة» وحدها يرى اليوم وحده كما كان.
///
/// الترتيب كالتقرير الماليّ: الفترة والمقارنة ← الشركات ← الفلاتر ← «حسب الشركة» ← البطاقات بفرقها ← الأعداد ← العدد يوماً بيوم ←
/// «قسّم حسب» (الشركة/الباقة/المدير/الموظّف/اليوم) ← الحركات يوماً يوماً + بحث ← التصدير (بالفلاتر حرفاً وكاملاً — المالك: «من
/// يختار فلاتر … ويطبع أو ينقر إكسل أو PDF يطلع على حسب الفلاتر»).
class ActivationsReportV2Screen extends StatefulWidget {
  const ActivationsReportV2Screen({super.key});

  /// ساعة التقرير (للاختبار).
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  State<ActivationsReportV2Screen> createState() => _ActivationsReportV2State();
}

typedef _Rows = ({bool ok, List<ActivityRow> rows, String? error, bool complete});

/// شركةٌ في «كل الشركات» كما وصلت (أو تنتظر، أو تعذّرت).
class _Co {
  _Co(this.c, {this.rows, this.reason, this.loading = false, this.complete = true});
  final MergedCompany c;
  List<ActivityRow>? rows;
  List<ActivityRow>? prev;
  bool prevDone = false;
  String? reason;
  bool loading;
  bool complete;

  bool get included => !loading && rows != null && reason == null;
}

class _ActivationsReportV2State extends State<ActivationsReportV2Screen> {
  static const _id = 'activations';
  static const _page = 40;
  static const _open = RpPrefs.openGroup;

  RpFilterValue? _f;
  String? _openTag;
  bool _requested = false;
  int _seq = 0;

  // الشركة المفتوحة
  List<ActivityRow>? _rows;
  List<ActivityRow>? _prev;
  bool _complete = true;
  bool _loading = true;
  String? _error;
  List<String>? _scopeIds;

  final _cos = <String, _Co>{};
  final _people = <String, ({List<RpPerson>? managers, List<RpPerson>? employees})>{};

  int _tab = 0;
  bool _tabAll = false;
  String _q = '';
  int _visible = _page;

  /// «رتّب حسب» فوق الحركات (المالك ٢٣ نوفمبر) — القواعد كالموقع حرفاً (core/util/order_rules.dart)، والمفتاح نفسه.
  static List<OrderField> get _rowFields => _rowFieldsTl.value;
  static final _rowFieldsTl = TlMemo(() => [
    rpDateField,
    OrderField('amount', tl('المبلغ'), OrderKind.number),
    OrderField('name', tl('الاسم'), OrderKind.text),
    OrderField('package', tl('الباقة'), OrderKind.text),
  ]);
  OrderValue _rowSort = rpDateDesc;

  bool get _merged => MergedMode.active.value;
  DateTime get _now => ActivationsReportV2Screen.clock();

  bool get _canAll => Perms.has('reports.activations');
  bool get _canToday => Perms.has('reports.daily_activations') && !providerHidesAction('reports.daily_activations');

  /// «التفعيلات اليوميّة» وحدها ⇒ اليوم وحده بلا مقارنة (معنى الصلاحيّة كما كان).
  bool get _todayOnly => !_canAll && _canToday;
  String get _perm => _canAll || !_canToday ? 'reports.activations' : 'reports.daily_activations';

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
    // «طريقة الدفع» (٢٤ نوفمبر): الورقة تعرضها حين تُفتح «الحوالات» للصفحة
    TransferPay.available.addListener(_onTp);
    unawaited(TransferPay.refresh());
    unawaited(_start());
  }

  @override
  void dispose() {
    PermissionsService.changes.removeListener(_onPerms);
    MergedMode.active.removeListener(_onMerged);
    TransferPay.available.removeListener(_onTp);
    super.dispose();
  }

  RpFilterValue _lock(RpFilterValue f) =>
      _todayOnly ? f.copyWith(range: RpRange.of(RpPreset.today, now: _now), compare: false) : f;

  Future<void> _start() async {
    _openTag = await MergedMode.openAdminId();
    final f = await RpPrefs.load(_id, now: _now, openTag: _openTag);
    if (!mounted) return;
    setState(() => _f = _lock(f));
    _loadIfAllowed();
  }

  /// «طريقة الدفع» (٢٤ نوفمبر): الحوالات تُفتح للصفحة بعد التحميل ⇒ الورقة تُظهرها والفلتر المحفوظ يعمل (محلّيّ — بلا طلب).
  void _onTp() {
    if (mounted) setState(() {});
  }

  void _onPerms() {
    if (mounted && !_requested) _loadIfAllowed();
  }

  void _onMerged() {
    if (!mounted || _f == null) return;
    setState(() {
      _rows = null;
      _prev = null;
      _cos.clear();
      _tab = 0;
    });
    if (_requested) _load();
  }

  void _loadIfAllowed() {
    if (_f == null || !(_canAll || _canToday)) return;
    _requested = true;
    _load();
  }

  Future<void> _load() {
    unawaited(_loadComm());
    return _merged ? _loadMerged() : _loadSingle();
  }

  /// «لم تُسحب / سُحبت» لسطور الحوالة (٢٦ نوفمبر): للصفحة المفتوحة وحدها (لا «كل الشركات»)، ومن له «تسوية الحساب» — غيره/تعذّر ⇒
  /// null فلا كلمة على السطور.
  Map<int, TwRowStatus>? _tw;
  int _twSeq = 0;

  Future<void> _loadTw(List<ActivityRow>? rows) async {
    final seq = ++_twSeq;
    final ids = _merged || rows == null || !TransferPay.available.value
        ? const <int>[]
        : [for (final r in rows) if (ActivationsView.isTransfer(r)) r.id];
    if (ids.isEmpty) {
      if (_tw != null && mounted) setState(() => _tw = null);
      return;
    }
    final m = await TransferPayApi.rowStatus(ids);
    if (!mounted || seq != _twSeq || _merged) return;
    setState(() => _tw = m);
  }

  /// «(سُدِّد)» (١٢ ديسمبر — المالك: «اذا مشترك سدد دين بحركه التفعيلات …» ثمّ «والتطبيق كملته»): حال دين سطور الدين (الآجل وما بقي
  /// من الجزئيّ) الآن؛ تعذّر ⇒ null فلا سطر على أيّ تفعيل. وفي «كل الشركات» (١٩ ديسمبر — المالك: «لازم يتعمم بكل الشركات») كلّ
  /// شركةٍ بمفتاحها ([_loadDsCo]) — أرقام السطور فريدةٌ بالسجلّ كلّه فتُجمع بخريطةٍ واحدة.
  Map<int, ActivationDebtState>? _ds;
  int _dsSeq = 0;

  // «ملاحظة العمليّة» (١٩ ديسمبر — المالك: «تمام ابدي»): ملاحظات سطور التفعيل/التمديد/الدين/التسديد من الخادم (بتعديلاتها وصلاحيّة
  // الإضافة) — وبلاها ما كُتب مع العمليّة نفسها (بيانات السطر). «كل الشركات»: كلّ شركةٍ بمفتاحها؛ أرقام السطور فريدةٌ بالسجلّ كلّه.
  Map<int, OpNote>? _notes;
  int _notesSeq = 0;
  static const _noteTypes = {'SUBSCRIBER_ACTIVATE', 'SUBSCRIBER_EXTEND', 'BALANCE_ADD', 'BALANCE_DEDUCT'};
  static const _notesCap = 1000;

  List<String> _noteIds(List<ActivityRow>? rows) => [
        for (final r in (rows ?? const <ActivityRow>[]).take(_notesCap))
          if (_noteTypes.contains(r.actionType.toUpperCase())) '${r.id}'
      ];

  Map<int, OpNote> _byInt(Map<String, OpNote> m) => {
        for (final e in m.entries)
          if (int.tryParse(e.key) != null) int.parse(e.key): e.value
      };

  Future<void> _loadNotes(List<ActivityRow>? rows) async {
    final seq = ++_notesSeq;
    final ids = _merged ? const <String>[] : _noteIds(rows);
    if (ids.isEmpty) {
      if (_notes != null && mounted) setState(() => _notes = null);
      return;
    }
    final m = await OpNotesApi.fetch(ids);
    if (!mounted || seq != _notesSeq || _merged || m == null) return;
    setState(() => _notes = _byInt(m));
  }

  Future<void> _loadNotesCo(MergedCompany c, List<ActivityRow>? rows, int seq) async {
    final ids = _noteIds(rows);
    if (ids.isEmpty) return;
    final m = await OpNotesApi.fetch(ids, key: c.key);
    if (!mounted || seq != _seq || !_merged || m == null || m.isEmpty) return;
    setState(() => _notes = {...?_notes, ..._byInt(m)});
  }

  OpNote? _noteOf(ActivityRow r) {
    final n = _notes?[r.id];
    if (n != null) return n;
    if ((r.opNote ?? '').isEmpty && (r.opNoteSub ?? '').isEmpty) return null;
    return OpNote(note: r.opNote, sub: r.opNoteSub);
  }

  Widget? _noteLine(ActivityRow r, {String? key}) {
    final n = _noteOf(r);
    if (n == null || (!n.has && !n.canEdit)) return null;
    return OpNoteRowLine(note: n, onTap: () => _openNote(r, n, key));
  }

  Future<void> _openNote(ActivityRow r, OpNote n, String? key) async {
    final res = await showOpNoteSheet(context,
        id: '${r.id}',
        companyKey: key,
        title: rpSubjectTitle(fullName: r.userFullName, target: r.targetName, username: r.userUsername, fallback: ''),
        subtitle: ActivationsView.kindWithVia(r, ActivationsView.kindOf(r)),
        note: n);
    if (res != null && mounted) setState(() => _notes = {...?_notes, r.id: res});
  }

  Future<void> _loadDs(List<ActivityRow>? rows) async {
    final seq = ++_dsSeq;
    final ids = _merged || rows == null ? const <int>[] : [for (final r in rows) if (ActivationsView.hasDebt(r)) r.id];
    if (ids.isEmpty) {
      if (_ds != null && mounted) setState(() => _ds = null);
      return;
    }
    final m = await ActivationDebtStateApi.fetch(ids);
    if (!mounted || seq != _dsSeq || _merged) return;
    setState(() => _ds = m);
  }

  /// «عمولة الموظف» على سطور عمليّاته الكاملة (٢٦ نوفمبر — المالك: «شون رح يميز ٥ الالف رحت للموظف») — للصفحة المفتوحة وحدها (لا
  /// «كل الشركات»؛ المسار لا يُوجَّه)، وبلا صلاحيّة الرواتب لا شيء (الخادم يردّ 403 ⇒ null).
  EmpCommissions? _comm;

  Future<void> _loadComm() async {
    final f = _f;
    if (_merged || f == null) {
      if (_comm != null) setState(() => _comm = null);
      return;
    }
    final c = await EmployeeCommissionsApi.fetch(f.range.from, f.range.to);
    if (!mounted || _merged || _f?.range.from != f.range.from || _f?.range.to != f.range.to) return;
    setState(() => _comm = c);
  }

  num? _commOf(ActivityRow r) => _merged ? _commMerged(r) : _comm?.of(r.id);

  /// «كل الشركات» (١٩ ديسمبر — المالك: «لازم يتعمم بكل الشركات»): «لم تُسحب» و«عمولة الموظف» لسطور شركةٍ بمفتاحها — أرقام السطور فريدةٌ
  /// بالسجلّ كلّه فتُجمع حال الحوالة بخريطةٍ واحدة، والعمولات بشركتها؛ تعذّر شركةٍ ⇒ سطورها بلا كلمة وحدها.
  final _commCos = <String, EmpCommissions>{};

  Future<void> _loadExtrasCo(MergedCompany c, List<ActivityRow>? rows, int seq) async {
    final f = _f;
    if (rows == null || f == null) return;
    final twIds = c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink
        ? [for (final r in rows) if (ActivationsView.isTransfer(r)) r.id]
        : const <int>[];
    final tw = twIds.isEmpty ? null : TransferPayApi.rowStatus(twIds, key: c.key);
    final comm = EmployeeCommissionsApi.fetch(f.range.from, f.range.to, key: c.key);
    final m = await tw;
    final k = await comm;
    if (!mounted || seq != _seq || !_merged) return;
    setState(() {
      if (m != null && m.isNotEmpty) _tw = {...?_tw, ...m};
      if (k != null) _commCos[c.key] = k;
    });
  }

  num? _commMerged(ActivityRow r) {
    for (final k in _commCos.values) {
      final v = k.of(r.id);
      if (v != null) return v;
    }
    return null;
  }

  void _apply(RpFilterValue v) {
    final locked = _lock(v);
    setState(() {
      _f = locked;
      _visible = _page;
    });
    unawaited(RpPrefs.save(_id, locked, openTag: _openTag));
    _load();
  }

  // ═══════════════ الفلاتر ⇒ الطلب ═══════════════

  List<String>? _actorIds(String group) {
    final f = _f!;
    if (f.managerMode != RpManagerMode.actor) return null;
    final picked = f.managers[group];
    if (picked == null || picked.isEmpty) return null;
    final ids = {...picked};
    if (f.withSubs) {
      final kids = <String, List<String>>{};
      for (final m in _people[group]?.managers ?? const <RpPerson>[]) {
        if (m.parentId != null) (kids[m.parentId!] ??= []).add(m.id);
      }
      final stack = [...picked];
      while (stack.isNotEmpty) {
        for (final k in kids[stack.removeLast()] ?? const <String>[]) {
          if (ids.add(k)) stack.add(k);
        }
      }
    }
    return ids.toList();
  }

  String? _ownerUsername(String group) {
    final f = _f!;
    if (f.managerMode != RpManagerMode.owner) return null;
    final id = f.managers[group]?.firstOrNull;
    if (id == null) return null;
    for (final m in _people[group]?.managers ?? const <RpPerson>[]) {
      if (m.id == id) return m.username;
    }
    return null;
  }

  /// موظّفو الشركة المختارون — واحدٌ أو أكثر (lib/api/employee_filter.dart).
  List<int> _employeeIds(String group) => [
        for (final s in _f!.employees[group] ?? const <String>{})
          if (int.tryParse(s) != null) int.parse(s),
      ];

  Future<void> _loadPeople(List<String?> keys) async {
    final want = [
      for (final k in keys)
        if (!_people.containsKey(k ?? _open)) k,
    ];
    if (want.isEmpty) return;
    final res = await Future.wait([for (final k in want) ReportPeopleApi.of(k)]);
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < want.length; i++) {
        _people[want[i] ?? _open] = res[i];
      }
    });
  }

  /// سطور الفترة كاملةً لنطاقٍ واحد (المفتوحة أو شركةٌ بمفتاحها): التفعيل والتمديد و«إضافة مشترك» صفحةً صفحة، الأحدث أوّلاً.
  Future<_Rows> _fetch(RpRange r, {required String group, required List<String>? ids}) async {
    final res = await Future.wait([
      for (final t in ActivationsView.types)
        ReportsApi.activitiesAll(
          from: r.from,
          to: r.to,
          activityType: t,
          userIds: ids,
          userManager: _ownerUsername(group),
          employeeIds: _employeeIds(group),
        ),
    ]);
    final rows = <({ActivityRow r, int at, int order})>[];
    var order = 0;
    for (final x in res) {
      for (final r in x.rows) {
        if (!ActivationsView.relevant(r)) continue;
        rows.add((r: r, at: ActivationsView.timeOf(r)?.millisecondsSinceEpoch ?? 0, order: order++));
      }
    }
    rows.sort((a, b) => a.at != b.at ? b.at.compareTo(a.at) : a.order.compareTo(b.order));
    final failed = res.where((x) => !x.ok).toList();
    return (
      ok: failed.isEmpty,
      rows: [for (final x in rows) x.r],
      error: failed.isEmpty ? null : (failed.first.error ?? 'common.load_failed'.tr()),
      complete: res.every((x) => x.complete),
    );
  }

  // ═══════════════ الجلب ═══════════════

  Future<void> _loadSingle() async {
    final seq = ++_seq;
    final f = _f!;
    setState(() {
      _loading = true;
      _error = null;
      _prev = null;
    });
    _scopeIds ??= await loadScopeUserIds();
    if (f.managers.isNotEmpty) await _loadPeople([null]);
    // موظّفون محفوظون ⇒ أسماؤهم للشارة ورأس الملفّ (بالخلفيّة — لا تؤخّر التقرير؛ كانت «موظّف، موظّف» حتى تُفتح الورقة)
    if (f.employees.isNotEmpty) unawaited(_loadPeople([for (final k in f.employees.keys) k == _open ? null : k]));
    if (!mounted || seq != _seq || _merged) return;
    final ids = _actorIds(_open) ?? _scopeIds;
    final cur = await _fetch(f.range, group: _open, ids: ids);
    if (!mounted || seq != _seq || _merged) return;
    setState(() {
      _loading = false;
      _rows = cur.ok ? cur.rows : null;
      _complete = cur.complete;
      _error = cur.ok ? null : cur.error;
      _visible = _page;
    });
    unawaited(_loadTw(cur.ok ? cur.rows : null));
    unawaited(_loadDs(cur.ok ? cur.rows : null));
    unawaited(_loadNotes(cur.ok ? cur.rows : null));
    if (!f.compare || _todayOnly || !cur.ok) return;
    final prev = await _fetch(f.range.previous, group: _open, ids: ids);
    if (!mounted || seq != _seq || _merged) return;
    setState(() => _prev = prev.ok && prev.complete ? prev.rows : null);
  }

  List<MergedCompany> get _countable => MergedDashboardApi.countable();

  List<MergedCompany> get _picked {
    final all = _countable;
    final sel = _f!.companies;
    final picked = sel.isEmpty ? all : all.where((c) => sel.contains(c.key)).toList();
    return picked.isEmpty ? all : picked;
  }

  static bool _supports(MergedCompany c) => c.provider != MergedProvider.ftth && c.provider != MergedProvider.fiberx;

  /// «(سُدِّد)» لسطور شركةٍ في «كل الشركات» بمفتاحها (١٩ ديسمبر) — تعذّرها ⇒ سطورها بلا قوسين وحدها، والبقيّة كما هي.
  Future<void> _loadDsCo(MergedCompany c, List<ActivityRow>? rows, int seq) async {
    final ids = rows == null ? const <int>[] : [for (final r in rows) if (ActivationsView.hasDebt(r)) r.id];
    if (ids.isEmpty) return;
    final m = await ActivationDebtStateApi.fetch(ids, key: c.key);
    if (!mounted || seq != _seq || !_merged || m == null || m.isEmpty) return;
    setState(() => _ds = {...?_ds, ...m});
  }

  Future<void> _loadMerged() async {
    final seq = ++_seq;
    final f = _f!;
    final cs = _picked;
    setState(() {
      _cos.clear();
      for (final c in cs) {
        _cos[c.key] = _Co(c, loading: true);
      }
      _visible = _page;
      _ds = null;
      _notes = null;
      _tw = null;
      _commCos.clear();
    });
    if (f.managers.isNotEmpty) await _loadPeople([for (final c in cs) c.key]);
    // موظّفون محفوظون ⇒ أسماؤهم للشارة ورأس الملفّ (بالخلفيّة — لا تؤخّر التقرير؛ كانت «موظّف، موظّف» حتى تُفتح الورقة)
    if (f.employees.isNotEmpty) unawaited(_loadPeople([for (final k in f.employees.keys) k == _open ? null : k]));
    if (!mounted || seq != _seq) return;
    await Future.wait([for (final c in cs) _loadCo(c, seq)]);
  }

  Future<void> _loadCo(MergedCompany c, int seq) async {
    final f = _f!;
    if (!_supports(c)) {
      setState(() => _cos[c.key] = _Co(c, reason: tl('لا تفعيلاتٍ تُقرأ لنوعها من هنا')));
      return;
    }
    if (MergedMode.pagePermAny(c.key, const ['reports.activations', 'reports.daily_activations']) == false) {
      setState(() => _cos[c.key] = _Co(c, reason: MergedMode.noAccess(tl('تفعيلاتها'))));
      return;
    }
    final ids = _actorIds(c.key) ?? [c.adminId];
    final r = await CompanyRoute.run(c.key, () => _fetch(f.range, group: c.key, ids: ids));
    if (!mounted || seq != _seq) return;
    setState(() => _cos[c.key] = _Co(c, rows: r.ok ? r.rows : null, reason: r.ok ? null : r.error, complete: r.complete));
    unawaited(_loadDsCo(c, r.ok ? r.rows : null, seq));
    unawaited(_loadNotesCo(c, r.ok ? r.rows : null, seq));
    unawaited(_loadExtrasCo(c, r.ok ? r.rows : null, seq));
    if (!f.compare || _todayOnly || !r.ok) return;
    final p = await CompanyRoute.run(c.key, () => _fetch(f.range.previous, group: c.key, ids: ids));
    if (!mounted || seq != _seq) return;
    setState(() {
      final co = _cos[c.key];
      if (co == null) return;
      co.prev = p.ok && p.complete ? p.rows : null;
      co.prevDone = true;
    });
  }

  void _retry(String key) {
    final co = _cos[key];
    if (co == null) return;
    setState(() => _cos[key] = _Co(co.c, loading: true));
    unawaited(_loadCo(co.c, _seq));
  }

  // ═══════════════ ما يُرسم ═══════════════

  /// اسم الباقة كما في «قسّم حسب الباقة» — وما بلا باقةٍ اسمٌ صريح يُختار أيضاً.
  static String _pkgName(ActivityRow r) => ActivationsView.packageNameOf(r);

  /// فلتر الباقة (بند المقترح ١٢) على سطور شركةٍ واحدة ([company] null = المفتوحة) — السطور كاملةٌ للفترة فالرقم صادق.
  List<ActivityRow> _byPackage(List<ActivityRow> rows, String? company) {
    final want = _f!.packages;
    if (want.isEmpty) return rows;
    return [for (final r in rows) if (want.contains(RpFilterValue.packageKey(company, _pkgName(r)))) r];
  }

  /// باقات الفترة لورقة الفلاتر — من السطور المقروءة (لا باقةٌ بلا حركة)، وفي «كل الشركات» باسم شركتها.
  List<(String, String)> get _packagesInPeriod {
    final out = <String, String>{};
    if (!_merged) {
      for (final r in _rows ?? const <ActivityRow>[]) {
        final n = _pkgName(r);
        out[RpFilterValue.packageKey(null, n)] = n;
      }
    } else {
      for (final co in _cos.values) {
        if (!co.included) continue;
        for (final r in co.rows!) {
          final n = _pkgName(r);
          out[RpFilterValue.packageKey(co.c.key, n)] = '$n · ${co.c.name}';
        }
      }
    }
    // المختارة قبلُ تبقى ظاهرةً ولو غابت عن هذه الفترة — لتُزال
    for (final k in _f!.packages) {
      out.putIfAbsent(k, () => _packageLabel(k));
    }
    final list = [for (final e in out.entries) (e.key, e.value)]..sort((a, b) => a.$2.compareTo(b.$2));
    return list;
  }

  String _packageLabel(String key) {
    final i = key.indexOf('|');
    final company = i <= 0 ? null : MergedMode.companyOf(key.substring(0, i))?.name;
    final name = i < 0 ? key : key.substring(i + 1);
    return company == null ? name : '$name · $company';
  }

  /// «طريقة الدفع» (٢٤ نوفمبر): لصفحةٍ فُتحت لها «الحوالات»، وفي «كل الشركات» حين بها ساس فور — وغيرها كما كان.
  List<(String, String)> get _payKinds =>
      (_merged ? _countable.any((c) => c.provider == MergedProvider.sas4) : TransferPay.available.value) ? PayKinds.options() : const [];

  /// المختارة منها مرتّبةً — null بلا فلتر (أو صفحةٌ لا تعرضه).
  List<String>? get _pays {
    if (_payKinds.isEmpty) return null;
    final p = PayKinds.sorted(_f?.pays ?? const <String>{});
    return p.isEmpty ? null : p;
  }

  Set<String> get _paysSet => {...?_pays};

  /// سطور الشاشة بعد النوع، وشركة كلّ سطر، والسابقة (null: لا مقارنة)، وهل اكتملت.
  ({List<ActivityRow> rows, Map<ActivityRow, String?> co, List<ActivityRow>? prev, bool complete})? _view() {
    final kinds = _f!.types;
    if (!_merged) {
      final r = _rows;
      if (r == null) return null;
      return (
        rows: _byPackage(ActivationsView.filter(r, kinds, pays: _paysSet), null),
        co: LinkedHashMap<ActivityRow, String?>.identity(),
        prev: _prev == null ? null : _byPackage(ActivationsView.filter(_prev!, kinds, pays: _paysSet), null),
        complete: _complete,
      );
    }
    final inc = [
      for (final co in _cos.values)
        if (co.included) co,
    ];
    if (inc.isEmpty) return null;
    final tagged = <({ActivityRow r, String key, int at, int order})>[];
    var order = 0;
    for (final co in inc) {
      for (final r in _byPackage(co.rows!, co.c.key)) {
        tagged.add((r: r, key: co.c.key, at: ActivationsView.timeOf(r)?.millisecondsSinceEpoch ?? 0, order: order++));
      }
    }
    tagged.sort((a, b) => a.at != b.at ? b.at.compareTo(a.at) : a.order.compareTo(b.order));
    final map = LinkedHashMap<ActivityRow, String?>.identity();
    for (final t in tagged) {
      map[t.r] = t.key;
    }
    final prevReady = inc.every((co) => co.prevDone && co.prev != null);
    return (
      rows: ActivationsView.filter([for (final t in tagged) t.r], kinds, pays: _paysSet),
      co: map,
      prev: prevReady ? ActivationsView.filter([for (final co in inc) ..._byPackage(co.prev!, co.c.key)], kinds, pays: _paysSet) : null,
      complete: inc.every((co) => co.complete),
    );
  }

  RpCompany _rp(MergedCompany c, {bool selected = true, String? note}) =>
      RpCompany(key: c.key, name: c.name, colorIndex: c.colorIndex, selected: selected, note: note);

  RpCompany? _coOf(ActivityRow r, Map<ActivityRow, String?> co) {
    final key = co[r];
    final c = key == null ? null : _cos[key];
    return c == null ? null : _rp(c.c);
  }

  // ═══════════════ الأفعال ═══════════════

  Future<void> _openFilters() async {
    final f = _f!;
    final merged = _merged;
    final keys = merged ? [for (final c in _countable) c.key] : [null];
    final sheetFuture = showModalBottomSheet<RpFilterValue>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        _sheetRefresh = () => setSheet(() {});
        return RpFilterSheet(
          subtitle: tl('التفعيلات · {0}', [f.range.name]),
          initial: f,
          now: _now,
          loadingPeople: keys.any((k) => !_people.containsKey(k ?? _open)),
          companies: merged ? [for (final c in _countable) _rp(c, selected: false)] : null,
          people: [
            for (final k in keys)
              RpPeopleGroup(
                key: k ?? _open,
                company: k == null ? null : _rp(MergedMode.companyOf(k)!, selected: false),
                managers: _people[k ?? _open]?.managers ?? const [],
                employees: _people[k ?? _open]?.employees ?? const [],
                error: _people.containsKey(k ?? _open) && _people[k ?? _open]!.managers == null && _people[k ?? _open]!.employees == null
                    ? tl('تعذّر جلب مدرائها وموظّفيها')
                    : null,
              ),
          ],
          types: [for (final e in ActivationsView.kindKeys.entries) (e.key, ActivationsView.kindLabel(e.value))],
          payKinds: _payKinds,
          packages: _packagesInPeriod,
        );
      }),
    );
    unawaited(_loadPeople(keys).then((_) => _sheetRefresh?.call()));
    final v = await sheetFuture;
    _sheetRefresh = null;
    if (v != null && mounted) {
      if (_todayOnly && v.range.preset != RpPreset.today) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tl('صلاحيّتك «التفعيلات اليوميّة» — اليوم وحده'))));
      }
      _apply(v);
    }
  }

  VoidCallback? _sheetRefresh;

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

  // ═══════════════ التصدير ═══════════════

  /// [fee]: عمود «منه زيادة الآجل» (٩ ديسمبر) — حين يوجد منها شيءٌ بالصفوف المصدَّرة وحدها، فملفّ من لا يستعملها كما كان.
  List<String> _columns({bool fee = false}) => [
        if (_merged) tl('الشركة'),
        tl('اسم المشترك'),
        tl('اليوزر'),
        tl('النوع'),
        tl('الباقة'),
        tl('المبلغ'),
        tl('منه بالدين'),
        if (fee) tl('منه زيادة الآجل'),
        tl('التاريخ'),
        tl('المنفذ'),
      ];

  List<double> _weights({bool fee = false}) => [if (_merged) 1.4, 2.2, 1.4, 1.2, 1.8, 1.2, 1.1, if (fee) 1.1, 1.4, 1.3];

  List<List<String>> _exportRows(List<ActivityRow> rows, Map<ActivityRow, String?> co, {bool fee = false}) => [
        for (final r in rows)
          (() {
            final k = ActivationsView.kindOf(r);
            final m = ActivationsView.moneyOf(r);
            final amount = k == ActKind.debt ? m.debt : (k == ActKind.cash ? m.cash : null);
            return [
              if (_merged) MergedMode.companyOf(co[r])?.name ?? '',
              rpSubjectTitle(fullName: r.userFullName, target: r.targetName, username: r.userUsername, fallback: ''),
              Sees.usernames ? (r.userUsername ?? '') : kHiddenWord,
              // «تفعيل نقدي · ماستر — لم تُسحب» (٢٦ نوفمبر): الملفّ كالسطر
              ActivationsView.kindWithVia(r, k, tw: _tw?[r.id], debt: _ds?[r.id]),
              r.packageName ?? '',
              amount == null || amount == 0 ? '' : '$amount',
              k == ActKind.cash && r.partialUnpaid > 0 ? '${r.partialUnpaid}' : '',
              if (fee) ActivationsView.creditFeeOf(r) > 0 ? '${ActivationsView.creditFeeOf(r)}' : '',
              exportTimeAr(r.createdAt),
              ActivationsView.actorOf(r),
            ];
          })(),
      ];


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

  /// المبلغ مال السطر كما يُعرض (نقداً أو بالدين؛ التمديد وما من الساس بلا مبلغ).
  static Object? _rowValue(ActivityRow r, String k) {
    switch (k) {
      case 'amount':
        final kd = ActivationsView.kindOf(r);
        if (kd == ActKind.extend || kd == ActKind.sas) return null;
        final m = ActivationsView.moneyOf(r);
        final a = kd == ActKind.debt ? m.debt : m.cash;
        return a == null || a == 0 ? null : a.abs();
      case 'name':
        return r.userFullName ?? r.targetName ?? r.userUsername;
      case 'package':
        return (r.packageName ?? '').isEmpty ? null : r.packageName;
    }
    return null;
  }

  static String? _dateOf(ActivityRow r) {
    final t = ActivationsView.timeOf(r);
    if (t != null) return iqDateOf(t);
    return r.createdAt.length >= 10 ? r.createdAt.substring(0, 10).replaceAll('-', '/') : null;
  }

  List<String> _exportDetails({required int count, String? drill, bool withSearch = true, required bool complete, bool sorted = false}) {
    final q = _q.trim();
    final inc = [
      for (final co in _cos.values)
        if (co.included) co.c.name,
    ];
    final out = [
      for (final co in _cos.values)
        if (!co.included) '${co.c.name} (${co.reason ?? 'تعذّرت'})',
    ];
    return [
      if (_merged) tl('الشركات: {0}', [inc.join(tl('، '))]),
      if (_merged && out.isNotEmpty) tl('خارج الملفّ: {0}', [out.join(tl('، '))]),
      for (final c in _chips()) c.label,
      if (drill != null) tl('الحركات: {0}', [drill]),
      if (withSearch && q.isNotEmpty) tl('بحث: «{0}»', [q]),
      if (sorted) orderLine(_rowFields, _rowSort) ?? '',
      tl('عدد الحركات: {0}', [count]),
      if (!complete) tl('ناقص: الفترة أطول من أن تُجلب كلّها مرّةً واحدة — صدّرها على أجزاء'),
    ];
  }

  bool get _busy => _merged ? _cos.values.any((c) => c.loading) || _cos.isEmpty : _loading;

  /// التصدير = ما على الشاشة حرفاً (النوع، ثمّ البطاقة الملموسة، ثمّ البحث)؛ السطور كاملةٌ أصلاً (صفحةً صفحة)، ورأس الملفّ يسمّي الفلاتر.
  Future<void> _exportAll(String how, {String title = '', bool Function(ActivityRow)? pick, String? drill, bool withSearch = true}) async {
    final v = _view();
    if (v == null) return;
    if (_busy) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tl('انتظر حتى تكتمل الأرقام ثمّ صدّر'))));
      return;
    }
    var rows = v.rows;
    if (pick != null) rows = rows.where(pick).toList();
    if (withSearch) rows = ActivationsView.search(rows, _q);
    // الملفّ بترتيب الشاشة («رتّب حسب») — نافذة الرقم بترتيبها هي (الأحدث أوّلاً)؛ ثمّ بالتسلسل: الأحدث أوّلاً ⇒ من الأقدم (rpFileOrder)
    final main = pick == null && withSearch;
    if (main) rows = sortList(rows, _rowSort, _rowFields, _rowValue);
    rows = rpFileOrder(rows, sort: main ? _rowSort : rpDateDesc);
    final t = title.isEmpty ? 'reports.activations'.tr() : title;
    // «ما يراه الموظّف»: لا عمود للزيادة لمن أُخفي عنه السعر
    final fee = Sees.prices && rows.any((r) => ActivationsView.creditFeeOf(r) > 0);
    final data = _exportRows(rows, v.co, fee: fee);
    final columns = _columns(fee: fee);
    final weights = _weights(fee: fee);
    final details = _exportDetails(count: data.length, drill: drill, withSearch: withSearch, complete: v.complete, sorted: main && _rowSort != rpDateDesc);
    final subtitle = '${_f!.range.name} · ${_f!.range.rangeText}';
    // بطاقات الشاشة في رأس الـPDF — حين تصف هذه الصفوف نفسها (لا بحث يحصرها ولا حركات بطاقة)
    final summary = pick == null && (!withSearch || _q.trim().isEmpty) ? rpPdfSummary(ActivationsView.kpis(v.rows, null)) : const <PdfStat>[];
    switch (how) {
      case 'pdf':
        return ReportExportActions.pdf(context,
            title: t, subtitle: subtitle, details: details, columns: columns, rows: data, columnWeights: weights, fileNameBase: 'activations',
            summary: summary);
      case 'excel':
        return ReportExportActions.csv(context,
            title: t, subtitle: subtitle, details: details, columns: columns, rows: data, fileNameBase: 'activations',
            summary: summary);
      default:
        return ReportExportActions.sharePdf(context,
            title: t, subtitle: subtitle, details: details, columns: columns, rows: data, columnWeights: weights, fileNameBase: 'activations',
            summary: summary);
    }
  }

  void _drill(RpKpi k, ({List<ActivityRow> rows, Map<ActivityRow, String?> co, List<ActivityRow>? prev, bool complete}) v) {
    final pick = ActivationsView.drill(k.id);
    final rows = v.rows.where(pick).toList();
    final scope = [
      _f!.range.name,
      if (_merged) [for (final co in _cos.values) if (co.included) co.c.name].join(tl('، ')),
    ].join(' · ');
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
          final shown = s.isEmpty ? rows : ActivationsView.search(rows, s);
          return RpDrillSheet(
            kpi: k,
            scope: scope,
            chips: [for (final c in _chips()) RpChip(c.label)],
            rows: RpRowsCard(
              query: q,
              total: shown.length,
              days: ActivationsView.days(shown,
                  companyOf: _merged ? (r) => _coOf(r, v.co) : null,
                  limit: 80,
                  commissionOf: _commOf,
                  twOf: (r) => _tw?[r.id],
                  debtOf: (r) => _ds?[r.id]),
              more: shown.length > 80 ? tl('الأولى 80 — كلّها بالتصدير') : null,
              onSearch: (x) => setLocal(() => q = x),
              empty: s.isEmpty ? null : tl('لا حركة تطابق «{0}»', [s]),
            ),
            onExport: () => _exportAll('share',
                title: k.label,
                pick: s.isEmpty ? pick : (r) => pick(r) && ActivationsView.search([r], s).isNotEmpty,
                drill: s.isEmpty ? k.label : tl('{0} — بحث «{1}»', [k.label, s]),
                withSearch: false),
          );
        });
      },
    );
  }

  // ═══════════════ الرقائق ═══════════════

  String _nameOf(String group, String id, {required bool manager}) {
    final list = manager ? _people[group]?.managers : _people[group]?.employees;
    for (final p in list ?? const <RpPerson>[]) {
      if (p.id == id) return p.name;
    }
    return manager ? tl('مدير') : tl('موظّف');
  }

  String _groupName(String group) => group == _open ? '' : ' (${MergedMode.companyOf(group)?.name ?? ''})';

  List<RpChip> _chips() {
    final f = _f!;
    final out = <RpChip>[];
    final owner = f.managerMode == RpManagerMode.owner;
    for (final e in f.managers.entries) {
      if (e.value.isEmpty) continue;
      final names = [for (final id in e.value) _nameOf(e.key, id, manager: true)].join(tl('، '));
      // «+ الفرعيّين» حين ضُمّوا فعلاً (الشجرة معروفة ولمن اختاره فرعيّون) — لا قبل أن يرسل الخادم parent_id
      final subs = !owner && f.withSubs && (_actorIds(e.key)?.length ?? 0) > e.value.length ? tl(' + الفرعيّين') : '';
      out.add(RpChip('${owner ? 'مدير المشترك' : 'المدير'}: $names$subs${_groupName(e.key)}', onRemove: () {
        final m = {...f.managers}..remove(e.key);
        _apply(f.copyWith(managers: m));
      }));
    }
    for (final e in f.employees.entries) {
      if (e.value.isEmpty) continue;
      final names = [for (final id in e.value) _nameOf(e.key, id, manager: false)].join(tl('، '));
      out.add(RpChip('${e.value.length > 1 ? 'الموظّفون' : 'الموظّف'}: $names${_groupName(e.key)}', onRemove: () {
        final m = {...f.employees}..remove(e.key);
        _apply(f.copyWith(employees: m));
      }));
    }
    if (f.types.isNotEmpty) {
      final labels = [
        for (final e in ActivationsView.kindKeys.entries)
          if (f.types.contains(e.key)) ActivationsView.kindLabel(e.value),
      ];
      out.add(RpChip(tl('النوع: {0}', [labels.join(tl('، '))]), onRemove: () => _apply(f.copyWith(types: const []))));
    }
    if (f.packages.isNotEmpty) {
      out.add(RpChip(tl('الباقة: {0}', [[for (final k in f.packages) _packageLabel(k)].join(tl('، '))]),
          onRemove: () => _apply(f.copyWith(packages: const {}))));
    }
    final pays = _pays;
    if (pays != null) out.add(RpChip(PayKinds.chip(pays), onRemove: () => _apply(f.copyWith(pays: const {}))));
    return out;
  }

  // ═══════════════ «قسّم حسب» ═══════════════

  List<String> get _tabs => [if (_merged) 'الشركة', 'الباقة', 'المدير', 'الموظّف', 'اليوم'];

  List<RpShare> _breakdown(({List<ActivityRow> rows, Map<ActivityRow, String?> co, List<ActivityRow>? prev, bool complete}) v) {
    final tab = _tabs[_tab.clamp(0, _tabs.length - 1)];
    RpCompany? co(ActivityRow r) => _merged ? _coOf(r, v.co) : null;
    switch (tab) {
      case 'الشركة':
        return ActivationsView.shares(v.rows, (r) => _coOf(r, v.co)?.name ?? '—', companyOf: co);
      case 'الباقة':
        return ActivationsView.shares(
            v.rows,
            (r) => (r.packageName ?? '').isNotEmpty
                ? r.packageName!
                : (ActivationsView.kindOf(r) == ActKind.extend ? tl('تمديد (بلا باقة)') : tl('بلا باقة')),
            companyOf: co);
      case 'المدير':
        return ActivationsView.shares(v.rows, (r) => (r.adminUsername ?? '—').trim(), companyOf: co);
      case 'الموظّف':
        return ActivationsView.shares(
            v.rows,
            (r) => (r.actingEmployeeFullName ?? '').trim().isNotEmpty ? r.actingEmployeeFullName!.trim() : tl('المدير نفسه'),
            companyOf: co);
      default:
        return ActivationsView.shares(v.rows, (r) {
          final t = ActivationsView.timeOf(r);
          return t == null ? '—' : iqDateOf(t);
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ReportPermissionGate(
      permission: _perm,
      title: 'reports.activations'.tr(),
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(
              _merged ? tl('التفعيلات · كل الشركات') : 'reports.activations'.tr(),
              style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
            ),
            iconTheme: IconThemeData(color: AppColors.textHi),
          ),
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            color: AppColors.brand,
            child: _f == null
                ? const LookLoading(child: Center(child: CircularProgressIndicator()))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                    children: _parts(),
                  ),
          ),
        ),
      ),
    );
  }

  List<Widget> _parts() {
    final f = _f!;
    // الرأس بسطرٍ واحد (المالك ٢٢ نوفمبر): الفترة و«قارن» و«الفلاتر»، وشاراتها تحته
    final parts = <Widget>[
      RpHeader(
        period: RpPeriod(name: f.range.name, range: f.range.rangeText),
        onPeriod: _todayOnly ? null : _openFilters,
        compareOn: f.compare,
        onCompare: _todayOnly ? null : () => _apply(f.copyWith(compare: !f.compare)),
        chips: _chips(),
        onFilters: _openFilters,
        onClear: () => _apply(f.cleared()),
      ),
    ];
    if (_todayOnly) {
      parts.add(Text(tl('صلاحيّتك «التفعيلات اليوميّة» — تُعرض تفعيلات اليوم وحده'),
          style: AppType.micro(color: AppColors.textMid), maxLines: 2));
    }
    if (_merged) {
      final picked = {for (final c in _picked) c.key};
      parts.add(RpCompanyChips(
        companies: [for (final c in _countable) _rp(c, selected: f.companies.isNotEmpty && picked.contains(c.key))],
        allSelected: f.companies.isEmpty,
        onAll: () => _apply(f.copyWith(companies: const {})),
        onToggle: _toggleCompany,
      ));
    }
    if (_merged) parts.add(_companyTable());

    if (!_merged && _loading && _rows == null) {
      parts.add(const Padding(padding: EdgeInsets.symmetric(vertical: Sp.huge), child: LookLoading(child: Center(child: CircularProgressIndicator()))));
      return _gapped(parts);
    }
    if (!_merged && _error != null && _rows == null) {
      parts.add(_errorPanel());
      return _gapped(parts);
    }
    final v = _view();
    if (v == null) {
      if (_merged && _cos.values.any((c) => c.loading)) {
        parts.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.xl),
          child: Center(child: Text(tl('جارٍ قراءة تفعيلات الشركات…'), style: AppType.muted(color: AppColors.textMid))),
        ));
      }
      return _gapped(parts);
    }
    final kpis = ActivationsView.kpis(v.rows, v.prev);
    parts.add(RpKpiGrid(kpis: kpis, compareWith: f.range.vsText, onTap: (k) => _drill(k, v)));
    if (kpis.length < 4) {
      parts.add(Text(tl('مبالغ التفعيل لا تصل من هذا الخادم بعد — الأعداد وحدها'), style: AppType.micro(color: AppColors.textMid)));
    }
    parts.add(RpCountsRow(items: ActivationsView.counts(v.rows)));
    // «يوماً بيوم» أُلغي من كلّ التقارير (المالك ٢٢ نوفمبر: «كراف يوماً بيوم من جميع التقارير حذفه»)
    final shares = _breakdown(v);
    final cap = _tabAll ? shares.length : 6;
    parts.add(RpBreakdownCard(
      fold: _fold('breakdown'),
      tabs: _tabs,
      selected: _tab.clamp(0, _tabs.length - 1),
      tone: RpTone.brand,
      shares: shares.take(cap).toList(),
      onTab: (i) => setState(() {
        _tab = i;
        _tabAll = false;
      }),
      more: shares.length > cap ? tl('عرض الكلّ ({0})', [shares.length]) : null,
      onMore: () => setState(() => _tabAll = true),
    ));
    final rows = sortList(ActivationsView.search(v.rows, _q), _rowSort, _rowFields, _rowValue);
    parts.add(RpRowsCard(
      fold: _fold('rows'),
      query: _q,
      total: rows.length,
      // بالتاريخ يوماً بيوم كما كانت؛ وبغيره قائمةٌ واحدة وتاريخ كلّ سطرٍ عليه
      days: _rowSort.key == 'date'
          ? ActivationsView.days(rows,
              companyOf: _merged ? (r) => _coOf(r, v.co) : null,
              limit: _visible,
              commissionOf: _commOf,
              twOf: (r) => _tw?[r.id],
              debtOf: (r) => _ds?[r.id],
              noteOf: (r) => _noteLine(r, key: _merged ? v.co[r] : null))
          : rpFlat(rows, _visible,
              (r) => ActivationsView.row(r,
                  company: _merged ? _coOf(r, v.co) : null,
                  commission: _commOf(r),
                  tw: _tw?[r.id],
                  debt: _ds?[r.id],
                  noteLine: _noteLine(r, key: _merged ? v.co[r] : null)),
              _dateOf),
      sort: RpRowsSort(fields: _rowFields, value: _rowSort, onPick: _pickSort),
      more: rows.length > _visible ? tl('عرض المزيد ({0})', [rows.length - _visible]) : null,
      onMore: () => setState(() => _visible += _page),
      onSearch: (q) => setState(() {
        _q = q;
        _visible = _page;
      }),
      note: v.complete ? null : tl('الفترة طويلة جدّاً — لم تُجلب كلّ حركاتها، فالأرقام قد تنقص'),
      empty: _q.trim().isEmpty ? tl('لا تفعيلات بهذه الفترة') : tl('لا حركة تطابق «{0}»', [_q.trim()]),
    ));
    parts.add(RpExportBar(
      onPdf: () => _exportAll('pdf'),
      onExcel: () => _exportAll('excel'),
      onShare: () => _exportAll('share'),
    ));
    return _gapped(parts);
  }

  List<Widget> _gapped(List<Widget> parts) => [
        for (var i = 0; i < parts.length; i++) ...[if (i > 0) const SizedBox(height: Sp.md), parts[i]],
      ];

  Widget _companyTable() {
    final lines = <RpCompanyLine>[];
    final outside = <String>[];
    for (final co in _cos.values) {
      if (co.loading) {
        lines.add(RpCompanyLine(company: _rp(co.c), state: RpCompanyState.loading));
        outside.add(tl('{0} (تُقرأ)', [co.c.name]));
      } else if (!co.included) {
        lines.add(RpCompanyLine(company: _rp(co.c, note: co.reason), state: RpCompanyState.failed));
        outside.add('${co.c.name} (${co.reason ?? 'تعذّرت'})');
      } else {
        final t = ActivationsView.totals(ActivationsView.filter(_byPackage(co.rows!, co.c.key), _f!.types, pays: _paysSet));
        lines.add(RpCompanyLine(
          company: _rp(co.c),
          a: t.known ? t.cash : null,
          b: t.known ? t.debt : null,
          c: t.activations + t.extends_,
        ));
      }
    }
    final inc = [
      for (final l in lines)
        if (l.state == RpCompanyState.ok) l,
    ];
    return RpCompanyTable(
      fold: _fold('companies'),
      heads: [tl('نقداً'), tl('بالدين'), tl('الحركات')],
      lines: lines,
      // مالٌ مجهولٌ في شركةٍ داخلة ⇒ المجموع «—» لا جمع المعروف وحده
      total: [
        inc.any((l) => l.a == null) ? null : inc.fold<num>(0, (a, l) => a + l.a!),
        inc.any((l) => l.b == null) ? null : inc.fold<num>(0, (a, l) => a + l.b!),
        inc.fold<num>(0, (a, l) => a + (l.c ?? 0)),
      ],
      outside: outside.isEmpty ? null : tl('خارج المجموع الآن: {0}', [outside.join(' · ')]),
      onTap: (c) => _apply(_f!.copyWith(companies: {c.key})),
      onRetry: (c) => _retry(c.key),
    );
  }

  Widget _errorPanel() => RpCard(
        child: Column(
          children: [
            Icon(LucideIcons.triangleAlert300, size: 28, color: AppColors.error),
            const SizedBox(height: Sp.sm),
            Text(_error ?? 'common.load_failed'.tr(), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
            const SizedBox(height: Sp.md),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(LucideIcons.refreshCw300, size: 16),
              label: Text('common.retry'.tr()),
            ),
          ],
        ),
      );
}
