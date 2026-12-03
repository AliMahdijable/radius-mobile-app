import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../api/employees_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../models/subscriber.dart';
import '../../services/employee_visibility.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../subscribers/subscriber_detail_screen.dart';
import 'sheets/employee_scopes_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ترويسة القراءة بمديرٍ آخر من مدراء الموظّف (الخادم يقبلها للقراءة وحدها — GET — ومن قائمته وحدها؛ الكتابة بها 409).
const String kEmpScopeHeader = 'x-emp-scope';

/// صفٌّ من «كل مدرائي»: المشترك ومديره (معرّف المدير الذي قُرئ منه).
class ScopedSubscriber {
  const ScopedSubscriber(this.sub, this.scopeId);
  final Subscriber sub;
  final String scopeId;
}

/// قائمة مديرٍ واحد — أو سبب تعذّرها.
class ScopeList {
  const ScopeList({required this.scope, this.rows = const [], this.error});
  final EmployeeScopeRef scope;
  final List<Subscriber> rows;
  final String? error;
}

/// مشتركو مدرائه كلّهم بلا تكرار: مشتركٌ يراه مديران (أحدهما تحت الآخر) يُنسب لمديره المباشر إن كان بينهم، وإلّا لأوّلهما — كالموقع.
@visibleForTesting
List<ScopedSubscriber> mergeScopeLists(List<ScopeList> lists) {
  final nameOf = {for (final l in lists) l.scope.id: (l.scope.username ?? '').toLowerCase()};
  final byKey = <String, ScopedSubscriber>{};
  final order = <String>[];
  for (final l in lists) {
    for (final s in l.rows) {
      final key = (s.idx ?? '').isNotEmpty ? 'i:${s.idx}' : 'u:${s.username.toLowerCase()}';
      final prev = byKey[key];
      final direct = (s.parentUsername ?? '').toLowerCase();
      if (prev == null) {
        order.add(key);
        byKey[key] = ScopedSubscriber(s, l.scope.id);
      } else if (direct.isNotEmpty && nameOf[l.scope.id] == direct && nameOf[prev.scopeId] != direct) {
        byKey[key] = ScopedSubscriber(s, l.scope.id);
      }
    }
  }
  return [for (final k in order) byKey[k]!];
}

/// ٢ ديسمبر — «كل مدرائي» (المالك: «اكو امكانيه اخلي يرى اكثر من مدير فرعي؟» ثمّ «التطبيق من تكمل الويب وتنشر نكمله») — كصفحة الموقع
/// `/my-managers`: مشتركو مدراء الموظّف كلّهم بقائمةٍ واحدة وجنب كلّ مشتركٍ مديره. القراءة لكلّ مديرٍ بترويسة [kEmpScopeHeader]؛
/// وفتح مشتركٍ لمديرٍ آخر يبدّل إليه أوّلاً ([switchEmployeeScope]) فتُخصم عمليّاته من رصيد مدير المشترك نفسه.
class EmployeeScopesAllScreen extends StatefulWidget {
  const EmployeeScopesAllScreen({super.key});

  /// منفذ الاختبار: قراءة قائمة مدير.
  @visibleForTesting
  static Future<ScopeList> Function(EmployeeScopeRef s) load = loadScope;

  /// `GET /api/v2/subscribers` بترويسة المدير ⇒ مشتركوه.
  static Future<ScopeList> loadScope(EmployeeScopeRef s) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers',
        options: Options(headers: {kEmpScopeHeader: s.id}),
      );
      final b = r.data ?? const {};
      if (b['success'] == false) return ScopeList(scope: s, error: (b['message'] ?? tl('تعذّرت القراءة')).toString());
      final data = b['data'] is List ? b['data'] as List : const [];
      return ScopeList(scope: s, rows: [
        for (final x in data)
          if (x is Map) Subscriber.fromJson(Map<String, dynamic>.from(x)),
      ]);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 emp scope list ${s.id}: $e');
      final m = e is DioException && e.response?.data is Map ? (e.response!.data as Map)['message']?.toString() : null;
      return ScopeList(scope: s, error: (m ?? '').trim().isEmpty ? tl('تعذّرت قراءة مشتركيه') : m!.trim());
    }
  }

  @override
  State<EmployeeScopesAllScreen> createState() => _EmployeeScopesAllScreenState();
}

enum _Filter { all, active, expired, debt }

class _EmployeeScopesAllScreenState extends State<EmployeeScopesAllScreen> {
  static const _page = 150;
  List<ScopeList>? _lists;
  String _focus = 'all';
  _Filter _filter = _Filter.all;
  String _q = '';
  int _shown = _page;
  String? _busy;
  String? _error;

  List<EmployeeScopeRef> get _scopes => PermissionsService.employeeScopes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _lists = null);
    final lists = await Future.wait([for (final s in _scopes) EmployeeScopesAllScreen.load(s)]);
    if (!mounted) return;
    setState(() => _lists = lists);
  }

  Future<void> _open(ScopedSubscriber r) async {
    if (_busy != null) return;
    final s = _scopes.where((x) => x.id == r.scopeId).firstOrNull;
    if (s == null) return;
    if (s.current) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SubscriberDetailScreen(sub: r.sub)));
      return;
    }
    setState(() {
      _busy = r.sub.idx ?? r.sub.username;
      _error = null;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(tl('يُفتح على المدير {0} — عمليّاتك عليه برصيده', [iso(s.name)]))),
    );
    final err = await switchEmployeeScope(context, s, then: (_) => SubscriberDetailScreen(sub: r.sub));
    if (!mounted || err == null) return;
    setState(() {
      _busy = null;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: Text(tl('كل مدرائي'), style: AppType.title(color: AppColors.textHi)),
      ),
      body: _scopes.length < 2
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(Sp.xl),
                child: Text(tl('هذه الشاشة لموظّفٍ تابعٍ لأكثر من مديرٍ فرعيّ.'),
                    textAlign: TextAlign.center, style: AppType.subtitle(color: AppColors.textMid)),
              ),
            )
          : _lists == null
              ? Center(child: CircularProgressIndicator(color: AppColors.brand))
              : RefreshIndicator(onRefresh: _load, child: _body(_lists!)),
    );
  }

  Widget _body(List<ScopeList> lists) {
    final merged = mergeScopeLists(lists);
    final count = <String, int>{};
    for (final r in merged) {
      count[r.scopeId] = (count[r.scopeId] ?? 0) + 1;
    }
    final needle = _q.trim().toLowerCase();
    final rows = [
      for (final r in merged)
        if ((_focus == 'all' || r.scopeId == _focus) &&
            switch (_filter) {
              _Filter.all => true,
              _Filter.active => !r.sub.isExpired,
              _Filter.expired => r.sub.isExpired,
              _Filter.debt => Sees.debts && r.sub.hasDebt,
            } &&
            (needle.isEmpty ||
                [
                  r.sub.fullName,
                  if (Sees.usernames) r.sub.username,
                  if (Sees.phones) r.sub.displayPhone,
                ].join(' ').toLowerCase().contains(needle)))
          r,
    ];
    final failed = [for (final l in lists) if (l.error != null) l];
    final nameOf = {for (final s in _scopes) s.id: s.name};
    return ListView(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
      children: [
        Text(tl('مشتركو مدرائك كلّهم — فتح مشتركٍ لمديرٍ آخر يبدّل إليه، وعمليّاتك عليه برصيد مديره.'),
            style: AppType.muted(color: AppColors.textMid)),
        const SizedBox(height: Sp.md),
        if (_error != null) ...[
          Container(
            key: const ValueKey('scopes-all-error'),
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(color: AppColors.dangerSoftBg, borderRadius: BorderRadius.circular(R.md)),
            child: Text(_error!, style: AppType.body(color: AppColors.error)),
          ),
          const SizedBox(height: Sp.md),
        ],
        for (final l in failed) ...[
          Text(tl('تعذّرت قراءة مشتركي {0}: {1}', [iso(l.scope.name), l.error]),
              key: ValueKey('scopes-all-failed-${l.scope.id}'), style: AppType.muted(color: AppColors.warning)),
          const SizedBox(height: Sp.xs),
        ],
        // المدراء: الكلّ أو واحد — بعدد مشتركيه
        Wrap(
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          children: [
            ChoiceChip(
              key: const ValueKey('scopes-all-focus-all'),
              label: Text(tl('الكلّ{0}', [Sees.counts ? ' (${merged.length})' : ''])),
              selected: _focus == 'all',
              onSelected: (_) => setState(() {
                _focus = 'all';
                _shown = _page;
              }),
            ),
            for (final s in _scopes)
              ChoiceChip(
                key: ValueKey('scopes-all-focus-${s.id}'),
                label: Text('${iso(s.name)}${Sees.counts ? ' (${count[s.id] ?? 0})' : ''}${s.current ? ' ✓' : ''}'),
                selected: _focus == s.id,
                onSelected: (_) => setState(() {
                  _focus = s.id;
                  _shown = _page;
                }),
              ),
          ],
        ),
        const SizedBox(height: Sp.sm),
        Wrap(
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          children: [
            for (final f in _Filter.values)
              if (f != _Filter.debt || Sees.debts)
                ChoiceChip(
                  label: Text(switch (f) {
                    _Filter.all => 'الكلّ',
                    _Filter.active => 'فعّال',
                    _Filter.expired => 'منتهي',
                    _Filter.debt => 'عليه دين',
                  }),
                  selected: _filter == f,
                  onSelected: (_) => setState(() {
                    _filter = f;
                    _shown = _page;
                  }),
                ),
          ],
        ),
        const SizedBox(height: Sp.sm),
        TextField(
          key: const ValueKey('scopes-all-search'),
          onChanged: (v) => setState(() {
            _q = v;
            _shown = _page;
          }),
          decoration: InputDecoration(
            hintText: Sees.usernames ? tl('ابحث بالاسم أو اليوزر') : tl('ابحث بالاسم'),
            prefixIcon: const Icon(Icons.search_rounded),
          ),
        ),
        const SizedBox(height: Sp.md),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.xl),
            child: Text(tl('لا مشتركين بهذا الاختيار'), textAlign: TextAlign.center, style: AppType.subtitle(color: AppColors.textMid)),
          ),
        for (final r in rows.take(_shown)) ...[
          _Row(
            key: ValueKey('scopes-all-row-${r.scopeId}-${r.sub.idx ?? r.sub.username}'),
            r: r,
            manager: nameOf[r.scopeId] ?? scopeLocalId(r.scopeId),
            busy: _busy == (r.sub.idx ?? r.sub.username),
            onTap: () => _open(r),
          ),
          const SizedBox(height: Sp.sm),
        ],
        if (rows.length > _shown)
          OutlinedButton(
            onPressed: () => setState(() => _shown += _page),
            child: Text(tl('عرض المزيد ({0})', [rows.length - _shown])),
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.r, required this.manager, required this.onTap, this.busy = false});
  final ScopedSubscriber r;
  final String manager;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = r.sub;
    final days = s.remainingDays;
    final status = s.isExpired ? tl('منتهي') : (days == null ? tl('فعّال') : tl('باقي {0}', [arDays(days)]));
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        child: Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.border),
          )),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(Sees.nameOf(s.fullName, s.username), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    if (Sees.usernames) ...[
                      const SizedBox(height: 2),
                      Text(iso(s.username), style: AppType.muted(color: AppColors.textMid)),
                    ],
                    const SizedBox(height: Sp.xs),
                    Wrap(
                      spacing: Sp.sm,
                      runSpacing: Sp.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(status, style: AppType.muted(color: s.isExpired ? AppColors.error : AppColors.brand)),
                        if (Sees.debts && s.hasDebt)
                          Text(tl('دين {0}', [formatIQD(s.debtAbs)]), style: AppType.muted(color: AppColors.error)),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.brandSoftBg,
                            borderRadius: BorderRadius.circular(R.pill),
                          ),
                          child: Text(tl('المدير: {0}', [iso(manager)]), style: AppType.muted(color: AppColors.brand)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (busy)
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))
              else
                Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    );
  }
}
