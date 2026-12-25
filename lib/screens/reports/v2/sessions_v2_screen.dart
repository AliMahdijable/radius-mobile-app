import 'dart:async';
import 'dart:collection';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/merged_dashboard_api.dart';
import '../../../api/reports_api.dart';
import '../../../core/util/ar_date.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/order_rules.dart';
import '../../../core/util/server_time.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/merged_company.dart';
import '../../../services/merged_mode.dart';
import '../../../services/balance_sub_names.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../widgets/report_export.dart';
import '../widgets/report_permission_gate.dart';
import 'report_kit.dart';
import 'report_prefs.dart';
import '../../../core/util/bytes_format.dart';
import '../../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الجلسات» على الشكل الموحّد (٢٢ نوفمبر — «كمل بقية التقارير»): المتّصلون الآن أو سجلّ الجلسات من الساس (أحدث 2000 صفّ —
/// الساس لا يعطي سجلّاً بفترة)، البحث باليوزر/IP/MAC من الخادم، والشركات و«حسب الشركة»، والأعداد والأحجام، و«قسّم حسب» المدير/اليوم،
/// والجلسات يوماً يوماً، والتصدير بالفلاتر حرفاً و«ناقص» عند 2000. [initialUsername] = «سجلّ الجلسات» من نافذة مشتركٍ بشركته.
class SessionsV2Screen extends StatefulWidget {
  const SessionsV2Screen({super.key, this.initialUsername, this.companyKey});

  final String? initialUsername;

  /// «كل الشركات»: سجلّ مشتركٍ من شركةٍ غير المفتوحة — يُطلب من شركته (موجَّهاً).
  final String? companyKey;

  @override
  State<SessionsV2Screen> createState() => _SessionsV2State();
}

typedef _Res = ({bool ok, List<SessionRow> rows, String? error, String? note});

class _Co {
  _Co(this.c, {this.rows, this.reason, this.loading = false, this.note});
  final MergedCompany c;
  List<SessionRow>? rows;
  String? reason;
  String? note;
  bool loading;

  bool get included => !loading && rows != null && reason == null;
}

class _SessionsV2State extends State<SessionsV2Screen> {
  static const _perm = 'reports.sessions';
  static const _cap = 2000;
  static const _page = 40;

  bool _online = true;
  String _field = 'username'; // username · ip · mac
  String _value = '';
  final _searchCtrl = TextEditingController();
  String? _manager; // مدير المشترك (من الصفوف)

  List<SessionRow>? _rows;
  String? _note;
  bool _loading = true;
  String? _error;
  int _seq = 0;
  final _cos = <String, _Co>{};
  final Set<String> _companies = {};

  int _tab = 0;
  bool _tabAll = false;
  int _visible = _page;

  /// «رتّب حسب» فوق الحركات (المالك ٢٣ نوفمبر) — القواعد كالموقع حرفاً (core/util/order_rules.dart)، والمفتاح نفسه.
  static List<OrderField> get _rowFields => _rowFieldsTl.value;
  static final _rowFieldsTl = TlMemo(() => [
    rpDateField,
    OrderField('down', tl('التحميل'), OrderKind.number),
    OrderField('up', tl('الرفع'), OrderKind.number),
    OrderField('name', tl('المشترك'), OrderKind.text),
  ]);
  OrderValue _rowSort = rpDateDesc;

  bool get _merged => MergedMode.active.value && widget.initialUsername == null;

  /// الاسم العربيّ للمشترك (المالك ٢٣ نوفمبر: «لازم بجميع التقارير اسم المشترك بالعربي الاولية اله») — من قائمة المشتركين
  /// المخبّأة، وللحساب الكبير أسماء الصفوف المعروضة وحدها ([BalanceSubNames]، كتقارير الأرصدة). لا أسماء في «كل الشركات»
  /// (القائمة لشركة الجلسة لا لكلّ شركة) ولا لموظّفٍ بلا «عرض المشتركين» — اليوزر عنوانٌ كما كان.
  late final BalanceSubNames _names = BalanceSubNames(companyKey: widget.companyKey);

  String? _nameOf(SessionRow s) => _merged ? null : _names.of(s.username ?? '');

  /// يكمل أسماء الصفوف المعروضة ممّا لم يُسأل عنه (لا شيء يُطلب مرّتين)، ويرسم حين يصل اسمٌ جديد.
  void _fillNames(Iterable<SessionRow> shown) {
    if (_merged) return;
    final users = [for (final s in shown) if ((s.username ?? '').trim().isNotEmpty) s.username!.trim()];
    if (users.isEmpty) return;
    unawaited(_names.fill(users).then((got) {
      if (got && mounted) setState(() {});
    }));
  }

  /// الأقسام الفرعيّة المطويّة (المالك ٢٢ نوفمبر: «المهمّات تظهر والفرعيّة هو ينقر عليها ويظهرها»).
  late final _folds = RpFolds('sessions', const {'rows': true});
  RpFold _fold(String s) => _folds.fold(s, setState);

  @override
  void initState() {
    super.initState();
    unawaited(_folds.load().then((_) {
      if (mounted) setState(() {});
    }));
    unawaited(OrderPrefs.load(OrderPrefs.rowsKey('sessions'), _rowFields, rpDateDesc).then((v) {
      if (mounted && v != _rowSort) setState(() => _rowSort = v);
    }));
    final u = widget.initialUsername?.trim() ?? '';
    if (u.isNotEmpty) {
      _online = false;
      _value = u;
      _searchCtrl.text = u;
    }
    MergedMode.active.addListener(_onMerged);
    PermissionsService.changes.addListener(_onPerms);
    _loadIfAllowed();
  }

  @override
  void dispose() {
    MergedMode.active.removeListener(_onMerged);
    PermissionsService.changes.removeListener(_onPerms);
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _requested = false;

  void _onPerms() {
    if (mounted && !_requested) _loadIfAllowed();
  }

  void _onMerged() {
    if (!mounted) return;
    setState(() {
      _rows = null;
      _cos.clear();
      _tab = 0;
    });
    if (_requested) _load();
  }

  void _loadIfAllowed() {
    if (!Perms.has(_perm) && widget.companyKey == null) return;
    _requested = true;
    _load();
  }

  Future<_Res> _fetch() => ReportsApi.sessions(
        onlineOnly: _online,
        limit: _cap,
        username: _field == 'username' && _value.isNotEmpty ? _value : null,
        ip: _field == 'ip' && _value.isNotEmpty ? _value : null,
        mac: _field == 'mac' && _value.isNotEmpty ? _value : null,
      );

  static bool _serves(MergedCompany c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink;

  List<MergedCompany> get _countable => MergedDashboardApi.countable();

  Future<void> _load() async {
    final seq = ++_seq;
    if (_merged) {
      final cs = _companies.isEmpty ? _countable : _countable.where((c) => _companies.contains(c.key)).toList();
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
            if (!_serves(c)) {
              setState(() => _cos[c.key] = _Co(c, reason: tl('لا جلساتٍ تُقرأ لنوعها من هنا')));
              return;
            }
            if (MergedMode.pagePermAny(c.key, const [_perm]) == false) {
              setState(() => _cos[c.key] = _Co(c, reason: MergedMode.noAccess(tl('جلساتها'))));
              return;
            }
            final r = await CompanyRoute.run(c.key, _fetch);
            if (!mounted || seq != _seq) return;
            setState(() => _cos[c.key] = _Co(c, rows: r.ok ? r.rows : null, reason: r.ok ? null : (r.error ?? tl('تعذّرت القراءة')), note: r.note));
          })(),
      ]);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await CompanyRoute.run(widget.companyKey, _fetch);
    if (!mounted || seq != _seq || _merged) return;
    setState(() {
      _loading = false;
      _rows = r.ok ? r.rows : null;
      _note = r.ok ? r.note : null;
      _error = r.ok ? null : (r.error ?? 'common.load_failed'.tr());
      _visible = _page;
    });
  }

  // ═══════════════ ما يُرسم ═══════════════

  static int _ms(SessionRow s) => parseSasLocal((s.startedAt ?? '').trim())?.millisecondsSinceEpoch ?? 0;

  ({List<SessionRow> rows, Map<SessionRow, String?> co, bool capped})? _view() {
    bool keep(SessionRow s) => _manager == null || s.userManager == _manager;
    if (!_merged) {
      final r = _rows;
      if (r == null) return null;
      return (rows: r.where(keep).toList(), co: LinkedHashMap<SessionRow, String?>.identity(), capped: r.length >= _cap);
    }
    final inc = [
      for (final co in _cos.values)
        if (co.included) co,
    ];
    if (inc.isEmpty) return null;
    final tagged = <({SessionRow s, String key, int at, int order})>[];
    var order = 0;
    for (final co in inc) {
      for (final s in co.rows!) {
        tagged.add((s: s, key: co.c.key, at: _ms(s), order: order++));
      }
    }
    tagged.sort((a, b) => a.at != b.at ? b.at.compareTo(a.at) : a.order.compareTo(b.order));
    final map = LinkedHashMap<SessionRow, String?>.identity();
    for (final t in tagged) {
      map[t.s] = t.key;
    }
    return (rows: [for (final t in tagged) if (keep(t.s)) t.s], co: map, capped: inc.any((co) => co.rows!.length >= _cap));
  }

  RpCompany _rp(MergedCompany c, {bool selected = true, String? note}) =>
      RpCompany(key: c.key, name: c.name, colorIndex: c.colorIndex, selected: selected, note: note);

  RpCompany? _coOf(SessionRow s, Map<SessionRow, String?> co) {
    final key = co[s];
    final c = key == null ? null : _cos[key];
    return c == null ? null : _rp(c.c);
  }

  /// المجاميع والصفوف والتصدير بدالّة الأحجام الموحّدة — تكبر حتى TB وPB (كانت تقف عند GB: «9022.83 GB»).
  static String bytes(num b) => formatBytes(b);

  RpRow _row(SessionRow s, {RpCompany? company}) {
    final t = parseSasLocal((s.startedAt ?? '').trim());
    final user = (s.username ?? '').trim();
    final name = _nameOf(s);
    final net = [
      if ((s.ipAddress ?? '').isNotEmpty) s.ipAddress!,
      if ((s.mac ?? '').isNotEmpty) s.mac!,
      if ((s.userManager ?? '').isNotEmpty) s.userManager!,
    ].join(' · ');
    return RpRow(
      icon: s.isOnline ? LucideIcons.wifi300 : LucideIcons.wifiOff300,
      tone: s.isOnline ? RpTone.money : RpTone.neutral,
      // «العربي ومن ثم اليوزر»: الاسم عنواناً، واليوزر بسطره تحته ثمّ سطر الشبكة — على 320 ×1.2 كان اليوزر الطويل ينكسر مع IP
      // في سطرٍ واحد ويُقصّ ما بعده؛ بلا اسمٍ السطر كما كان
      // «ما يراه الموظّف»: اليوزر مخفيّ ⇒ الاسم وإلّا «بلا اسم»، ولا سطر يوزر
      title: name ?? (Sees.usernames ? (s.username ?? '—') : kNoNameWord),
      detail: name != null && user.isNotEmpty && Sees.usernames ? '${iso(user)}\n$net' : net,
      // اليوزر الطويل وسطر الشبكة على 320 ×1.2 قد يأخذان ستّة أسطر — لا قصّ (بلا اسمٍ كما كان)
      detailLines: name != null && user.isNotEmpty && Sees.usernames ? 6 : 2,
      amount: null,
      // سطران قصيران: ↓ فوق ↑ (كالموقع) — سطرٌ واحد كان يأخذ نصف السطر فيُقصّ الاسم وسطر الشبكة على 320–390
      trailing: s.bytesIn > 0 || s.bytesOut > 0 ? '↓${bytes(s.bytesIn)}\n↑${bytes(s.bytesOut)}' : null,
      time: t == null ? '' : clock12Ar(t),
      company: company,
    );
  }

  List<RpDay> _days(List<SessionRow> rows, Map<SessionRow, String?> co, {int? limit}) {
    final byDay = <String, List<SessionRow>>{};
    final order = <String>[];
    for (final s in rows) {
      final t = parseSasLocal((s.startedAt ?? '').trim());
      final key = t == null ? '' : iqDateOf(t);
      if (!byDay.containsKey(key)) order.add(key);
      (byDay[key] ??= []).add(s);
    }
    final out = <RpDay>[];
    var left = limit ?? 1 << 30;
    for (final k in order) {
      if (left <= 0) break;
      final all = byDay[k]!;
      final shown = all.take(left).toList();
      left -= shown.length;
      out.add(RpDay(
        date: k.isEmpty ? tl('بلا تاريخ') : k,
        count: all.length,
        sum: 0,
        rows: [for (final s in shown) _row(s, company: _merged ? _coOf(s, co) : null)],
      ));
    }
    return out;
  }

  List<RpShare> _shares(List<SessionRow> rows, String Function(SessionRow) keyOf) {
    final acc = <String, int>{};
    for (final s in rows) {
      acc[keyOf(s)] = (acc[keyOf(s)] ?? 0) + 1;
    }
    final total = rows.length;
    final list = acc.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in list) RpShare(name: e.key, amount: 0, count: e.value, share: total == 0 ? 0 : e.value / total)];
  }

  List<String> get _tabs => [if (_merged) 'الشركة', 'المدير', if (!_online) 'اليوم'];


  /// «رتّب حسب»: نقرة حقل — يرتّب أو يقلب، ويرجع لأوّل الصفحة، ويُحفظ للتقرير.
  void _pickSort(String key) {
    for (final f in _rowFields) {
      if (f.key != key) continue;
      final next = nextOrder(_rowSort, f);
      setState(() {
        _rowSort = next;
        _visible = _page;
      });
      unawaited(OrderPrefs.save(OrderPrefs.rowsKey('sessions'), next));
      return;
    }
  }

  /// «المشترك» بالاسم العربيّ حين تُعرف الأسماء كلّها (لا الحساب الكبير: أسماؤه تصل للصفوف المعروضة وحدها فالترتيب بها يقفز).
  Object? _rowValue(SessionRow s, String k) => switch (k) {
        'down' => s.bytesIn,
        'up' => s.bytesOut,
        'name' => (_names.complete ? _nameOf(s) : null) ?? s.username,
        _ => null,
      };

  static String? _dateOf(SessionRow s) {
    final t = parseSasLocal((s.startedAt ?? '').trim());
    return t == null ? null : iqDateOf(t);
  }

  // ═══════════════ التصدير ═══════════════

  List<String> _details(int count, bool capped) {
    final inc = [for (final co in _cos.values) if (co.included) co.c.name];
    final out = [for (final co in _cos.values) if (!co.included) '${co.c.name} (${co.reason ?? 'تعذّرت'})'];
    return [
      _online ? tl('المتّصلون الآن') : tl('سجلّ الجلسات'),
      if (_merged) tl('الشركات: {0}', [inc.join(tl('، '))]),
      if (_merged && out.isNotEmpty) tl('خارج الملفّ: {0}', [out.join(tl('، '))]),
      if (_value.trim().isNotEmpty) tl('بحث ({0}): «{1}»', [_field == 'ip' ? 'IP' : (_field == 'mac' ? 'MAC' : tl('اليوزر')), _value.trim()]),
      if (_manager != null) tl('مدير المشترك: {0}', [_manager]),
      if (_rowSort != rpDateDesc) orderLine(_rowFields, _rowSort) ?? '',
      tl('عدد الصفوف: {0}', [count]),
      if (!_online && _note != null) tl('ملاحظة: {0}', [_note]),
      if (capped) tl('ناقص: بلغ الحدّ ({0} صفّ من الساس) — ضيّق البحث لترى الباقي', [_cap]),
    ];
  }

  Future<void> _export(String how) async {
    final v = _view();
    if (v == null || (_merged ? _cos.values.any((c) => c.loading) : _loading)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tl('انتظر حتى تكتمل الجلسات ثمّ صدّر'))));
      return;
    }
    // عمود «الاسم» حين عُرف اسمٌ على الأقلّ — ما على الشاشة
    final withNames = !_merged && v.rows.any((s) => _nameOf(s) != null);
    // الملفّ بترتيب الشاشة («رتّب حسب») ثمّ بالتسلسل: الأحدث أوّلاً ⇒ من الأقدم (rpFileOrder)
    final rows = [
      for (final s in rpFileOrder(sortList(v.rows, _rowSort, _rowFields, _rowValue), sort: _rowSort))
        [
          if (_merged) MergedMode.companyOf(v.co[s])?.name ?? '',
          if (withNames) _nameOf(s) ?? '',
          Sees.usernames ? (s.username ?? '') : kHiddenWord,
          s.ipAddress ?? '',
          s.mac ?? '',
          s.userManager ?? '',
          bytes(s.bytesIn),
          bytes(s.bytesOut),
          exportLocalAr(s.startedAt),
          exportLocalAr(s.endedAt),
          s.isOnline ? 'subscribers.status_online'.tr() : 'subscribers.status_expired'.tr(),
        ],
    ];
    final columns = [
      if (_merged) tl('الشركة'),
      if (withNames) tl('الاسم'),
      'reports.col_username'.tr(),
      'IP',
      'MAC',
      'reports.col_manager'.tr(),
      'subscribers.label_download'.tr(),
      'subscribers.label_upload'.tr(),
      'reports.col_start'.tr(),
      'reports.col_end'.tr(),
      'subscribers.status'.tr(),
    ];
    final title = _online ? 'reports.online_sessions'.tr() : 'reports.all_sessions'.tr();
    final details = _details(rows.length, v.capped);
    final base = _online ? 'sessions_online' : 'sessions_all';
    switch (how) {
      case 'pdf':
        return ReportExportActions.pdf(context, title: title, details: details, columns: columns, rows: rows, fileNameBase: base);
      case 'excel':
        return ReportExportActions.csv(context, title: title, details: details, columns: columns, rows: rows, fileNameBase: base);
      default:
        return ReportExportActions.sharePdf(context, title: title, details: details, columns: columns, rows: rows, fileNameBase: base);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ReportPermissionGate(
      permission: _perm,
      title: 'reports.sessions'.tr(),
      companyKey: widget.companyKey,
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(
              widget.initialUsername != null
                  ? (Sees.usernames ? tl('سجلّ جلسات {0}', [widget.initialUsername]) : tl('سجلّ الجلسات'))
                  : (_merged ? tl('الجلسات · كل الشركات') : 'reports.sessions'.tr()),
              style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
            ),
            iconTheme: IconThemeData(color: AppColors.textHi),
          ),
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            color: AppColors.brand,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
              children: _parts(),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _parts() {
    final parts = <Widget>[
      SheetSegmented(
        labels: [tl('المتّصلون الآن'), tl('سجلّ الجلسات')],
        selectedIndex: _online ? 0 : 1,
        onSelect: (i) {
          if ((i == 0) == _online) return;
          setState(() {
            _online = i == 0;
            _tab = 0;
            _manager = null;
          });
          _load();
        },
      ),
      _searchBox(),
    ];
    if (_merged) {
      parts.add(RpCompanyChips(
        companies: [for (final c in _countable) _rp(c, selected: _companies.contains(c.key))],
        allSelected: _companies.isEmpty,
        onAll: () {
          setState(_companies.clear);
          _load();
        },
        onToggle: (c) {
          setState(() => _companies.contains(c.key) ? _companies.remove(c.key) : _companies.add(c.key));
          if (_companies.length == _countable.length) _companies.clear();
          _load();
        },
      ));
    }
    if (_manager != null) {
      parts.add(RpFilterBar(chips: [RpChip(tl('مدير المشترك: {0}', [_manager]), onRemove: () => setState(() => _manager = null))]));
    }
    if (_merged) parts.add(_companyTable());
    if (!_merged && _loading && _rows == null) {
      parts.add(const Padding(padding: EdgeInsets.symmetric(vertical: Sp.huge), child: Center(child: CircularProgressIndicator())));
      return _gapped(parts);
    }
    if (!_merged && _rows == null) {
      parts.add(RpCard(
        child: Column(children: [
          Icon(LucideIcons.triangleAlert300, size: 28, color: AppColors.error),
          const SizedBox(height: Sp.sm),
          Text(_error ?? 'common.load_failed'.tr(), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
          const SizedBox(height: Sp.md),
          OutlinedButton.icon(onPressed: _load, icon: const Icon(LucideIcons.refreshCw300, size: 16), label: Text('common.retry'.tr())),
        ]),
      ));
      return _gapped(parts);
    }
    final v = _view();
    if (v == null) {
      if (_merged && _cos.values.any((c) => c.loading)) {
        parts.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.xl),
          child: Center(child: Text(tl('جارٍ قراءة جلسات الشركات…'), style: AppType.muted(color: AppColors.textMid))),
        ));
      }
      return _gapped(parts);
    }
    final users = {for (final s in v.rows) s.username ?? ''}..remove('');
    final down = v.rows.fold<num>(0, (a, s) => a + s.bytesIn);
    final up = v.rows.fold<num>(0, (a, s) => a + s.bytesOut);
    parts.add(RpKpiGrid(compareWith: '', kpis: [
      RpKpi(label: _online ? tl('المتّصلون') : tl('الجلسات'), value: v.rows.length, isCount: true, icon: LucideIcons.wifi300, tone: RpTone.brand),
      RpKpi(label: tl('المشتركون'), value: users.length, isCount: true, icon: LucideIcons.users300, tone: RpTone.info),
      RpKpi(label: tl('التحميل'), value: down, display: bytes(down), icon: LucideIcons.download300, tone: RpTone.money),
      RpKpi(label: tl('الرفع'), value: up, display: bytes(up), icon: LucideIcons.upload300, tone: RpTone.neutral),
    ]));
    if (!_online && _note != null) {
      parts.add(Text(_note!, style: AppType.micro(color: AppColors.textMid), maxLines: 3));
    }
    final tab = _tabs[_tab.clamp(0, _tabs.length - 1)];
    final shares = switch (tab) {
      'الشركة' => _shares(v.rows, (s) => _coOf(s, v.co)?.name ?? '—'),
      'المدير' => _shares(v.rows, (s) => (s.userManager ?? '').trim().isEmpty ? '—' : s.userManager!.trim()),
      _ => _shares(v.rows, (s) {
          final t = parseSasLocal((s.startedAt ?? '').trim());
          return t == null ? '—' : iqDateOf(t);
        }),
    };
    final cap = _tabAll ? shares.length : 6;
    parts.add(RpBreakdownCard(
      fold: _fold('breakdown'),
      tabs: _tabs,
      selected: _tab.clamp(0, _tabs.length - 1),
      tone: RpTone.brand,
      countOnly: true,
      unit: _online ? tl('متّصل') : tl('جلسة'),
      shares: shares.take(cap).toList(),
      onTab: (i) => setState(() {
        _tab = i;
        _tabAll = false;
      }),
      more: shares.length > cap ? tl('عرض الكلّ ({0})', [shares.length]) : null,
      onMore: () => setState(() => _tabAll = true),
    ));
    if (tab == 'المدير' && shares.isNotEmpty && _manager == null) {
      parts.add(Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
        for (final s in shares.take(8))
          if (s.name != '—') SheetQuickChip(label: tl('حصر بـ{0}', [s.name]), selected: false, onTap: () => setState(() => _manager = s.name)),
      ]));
    }
    final sorted = sortList(v.rows, _rowSort, _rowFields, _rowValue);
    _fillNames(sorted.take(_visible));
    parts.add(RpRowsCard(
      fold: _fold('rows'),
      total: v.rows.length,
      // بالتاريخ يوماً بيوم كما كانت؛ وبغيره قائمةٌ واحدة وتاريخ كلّ سطرٍ عليه
      days: _rowSort.key == 'date'
          ? _days(sorted, v.co, limit: _visible)
          : rpFlat(sorted, _visible, (s) => _row(s, company: _merged ? _coOf(s, v.co) : null), _dateOf),
      sort: RpRowsSort(fields: _rowFields, value: _rowSort, onPick: _pickSort),
      more: v.rows.length > _visible ? tl('عرض المزيد ({0})', [v.rows.length - _visible]) : null,
      onMore: () => setState(() => _visible += _page),
      note: v.capped ? tl('بلغ الحدّ ({0} صفّ من الساس) — ضيّق البحث لترى الباقي', [_cap]) : null,
      empty: _online ? tl('لا متّصلين الآن') : tl('لا جلسات'),
    ));
    parts.add(RpExportBar(onPdf: () => _export('pdf'), onExcel: () => _export('excel'), onShare: () => _export('share')));
    return _gapped(parts);
  }

  Widget _searchBox() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _searchCtrl,
            textInputAction: TextInputAction.search,
            onSubmitted: (v) {
              setState(() => _value = v.trim());
              _load();
            },
            decoration: InputDecoration(
              isDense: true,
              hintText: _field == 'ip' ? tl('ابحث بالـIP') : (_field == 'mac' ? tl('ابحث بالـMAC') : tl('ابحث باليوزر')),
              prefixIcon: const Icon(LucideIcons.search300, size: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md)),
            ),
          ),
        ),
        const SizedBox(width: Sp.sm),
        DropdownButton<String>(
          value: _field,
          underline: const SizedBox.shrink(),
          items: [
            DropdownMenuItem(value: 'username', child: Text(tl('يوزر'))),
            DropdownMenuItem(value: 'ip', child: Text('IP')),
            DropdownMenuItem(value: 'mac', child: Text('MAC')),
          ],
          onChanged: (f) => setState(() => _field = f ?? 'username'),
        ),
      ],
    );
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
        final r = co.rows!;
        lines.add(RpCompanyLine(
          company: _rp(co.c),
          a: r.length,
          b: {for (final s in r) s.username ?? ''}.where((u) => u.isNotEmpty).length,
          c: r.where((s) => s.isOnline).length,
        ));
      }
    }
    final inc = [for (final l in lines) if (l.state == RpCompanyState.ok) l];
    return RpCompanyTable(
      fold: _fold('companies'),
      heads: [tl('الجلسات'), tl('المشتركون'), tl('متّصل')],
      lines: lines,
      total: [
        inc.fold<num>(0, (a, l) => a + (l.a ?? 0)),
        inc.fold<num>(0, (a, l) => a + (l.b ?? 0)),
        inc.fold<num>(0, (a, l) => a + (l.c ?? 0)),
      ],
      outside: outside.isEmpty ? null : tl('خارج المجموع الآن: {0}', [outside.join(' · ')]),
      onTap: (c) {
        setState(() => _companies
          ..clear()
          ..add(c.key));
        _load();
      },
      onRetry: (c) => _load(),
    );
  }
}
