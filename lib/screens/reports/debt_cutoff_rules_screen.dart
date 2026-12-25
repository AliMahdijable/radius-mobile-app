import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart';
import '../../api/debt_cutoff_rules_api.dart';
import '../../core/util/arabic_text.dart' show latinDigits;
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/fit_line.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/skeleton.dart';
import 'debt_cutoff_screen.dart' show DcDayChip;
import 'v2/report_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// «الإيقاف المجدول» (٥ ديسمبر — المالك: «نضيف ميزة إيقاف المديونين المجدولة… كل أسبوع، كل شهر، كل تاريخ من شهر معين، كل يوم من
/// تاريخ شهر، كل يوم من أسبوع… ويختار السكوب مالته… وأكثر من، أقل من»): قواعد الصفحة بموعدها التالي ونتيجة آخر تشغيلٍ وسجلّه، وإيقافٌ
/// مؤقّت بمفتاحها، وتعديلٌ وحذف — وورقة القاعدة بمعاينةٍ قبل الحفظ (كم تشمل الآن وبكم، ومن استُبعد ولماذا، وأوّل تشغيلٍ ووقت التحذير).
/// الحساب كلّه بالخادم. الموظّف بلا «تعديل الإعدادات» يرى القواعد والأزرار مقفلةً بمكانها.
class DebtCutoffRulesScreen extends StatefulWidget {
  const DebtCutoffRulesScreen({super.key, required this.canManage, required this.masterEnabled, this.routeKey});
  final bool canManage;

  /// «كل الشركات» (١٧ ديسمبر): شركة قسم «إيقاف المدينين» — قراءات القواعد وكتاباتها لها صراحةً؛ null = المفتوحة كما كانت.
  final String? routeKey;

  /// «إيقاف المدينين» مشغّلة؟ القواعد لا تشتغل وهي مطفأة.
  final bool masterEnabled;

  static String get title => tl('الإيقاف المجدول');

  @override
  State<DebtCutoffRulesScreen> createState() => _DebtCutoffRulesScreenState();
}

class _DebtCutoffRulesScreenState extends State<DebtCutoffRulesScreen> {
  DcRules? _data;
  bool _loading = true;
  String? _error;
  bool _busy = false;
  final Set<int> _open = {};
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() => _error = null);
    final r = await dcAt(widget.routeKey, DebtCutoffRulesApi.list);
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      if (r.ok) {
        _data = r.data;
      } else {
        _error = r.message ?? tl('تعذّر جلب القواعد');
      }
    });
  }

  void _say(String text, {bool error = false}) {
    if (!mounted) return;
    showSheetSnack(context, text, isError: error);
  }

  Future<void> _edit([DcRule? r]) async {
    if (!widget.canManage) {
      showNoPermission(context, action: true);
      return;
    }
    final saved = await showDcRuleSheet(context, initial: r, routeKey: widget.routeKey);
    if (saved == null || !mounted) return;
    _say(r == null ? tl('حُفظت القاعدة') : tl('عُدّلت القاعدة'));
    _load();
  }

  Future<void> _toggle(DcRule r, bool on) async {
    if (!widget.canManage) {
      showNoPermission(context, action: true);
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    final res = await dcAt(widget.routeKey, () => DebtCutoffRulesApi.setEnabled(r.id, on));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!res.ok) {
      _say(res.message ?? tl('تعذّر الحفظ'), error: true);
      return;
    }
    _say(on ? tl('استُؤنفت القاعدة — موعدها القادم {0}', [dcWhen(res.data!.nextAtMs)]) : tl('أُوقفت القاعدة مؤقّتاً'));
    _load();
  }

  Future<void> _delete(DcRule r) async {
    if (!widget.canManage) {
      showNoPermission(context, action: true);
      return;
    }
    final ok = await showConfirmSheet(
      context,
      title: tl('حذف القاعدة'),
      message: tl('مَن أصبح «مستحقّاً للإيقاف» بسببها ولم تتّخذ فيه قراراً يخرج من القائمة. أمّا من أُوقفوا بسببها فيعودون عند السداد، أو شغّلهم يدويّاً.'),
      confirmLabel: tl('احذفها'),
      icon: LucideIcons.trash2300,
      tone: AppTone.danger,
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final res = await dcAt(widget.routeKey, () => DebtCutoffRulesApi.delete(r.id));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!res.ok) {
      _say(res.message ?? tl('تعذّر حذف القاعدة'), error: true);
      return;
    }
    _say(tl('حُذفت القاعدة'));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: FitTitle(DebtCutoffRulesScreen.title, style: AppType.title(color: AppColors.textHi)),
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    if (_loading) return const LookLoading(child: Center(child: CircularProgressIndicator()));
    final d = _data;
    if (d == null) {
      return ListView(padding: const EdgeInsets.all(Sp.lg), children: [
        RpCard(
          key: const ValueKey('dcr-error'),
          child: Column(children: [
            Icon(LucideIcons.cloudAlert300, size: 28, color: AppColors.error),
            const SizedBox(height: Sp.sm),
            Text(_error ?? tl('تعذّر جلب القواعد'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.error)),
            TextButton(key: const ValueKey('dcr-retry'), onPressed: _load, child: Text(tl('أعد المحاولة'))),
          ]),
        ),
      ]);
    }
    final full = d.rules.length >= d.max;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('dcr-page'),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
        children: [
          RpCard(
            key: const ValueKey('dcr-intro'),
            child: Text(
              tl('قواعد توقف المدينين في مواعيد تختارها — كلّ يوم، أو أيّامٍ من الأسبوع، أو تواريخ من الشهر، أو مرّةً واحدة — وتشمل من عليه '
                  'نوع الدين والمبلغ اللذين تحدّدهما. لا يُوقَف أحدٌ ليلاً، ولا تشمل المستثنَين ولا «راجع حسابه» ولا المؤجَّلين، ويعود المشترك للعمل عند السداد.'),
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
            ),
          ),
          if (!widget.masterEnabled) ...[
            const SizedBox(height: Sp.sm),
            RpCard(
              key: const ValueKey('dcr-master-off'),
              child: Text(
                tl('«إيقاف المدينين» متوقّفة — لن تعمل القواعد حتى تشغّلها من الإعدادات.'),
                style: AppType.muted(color: AppColors.warning).copyWith(fontWeight: FontWeight.w700, height: 1.6),
              ),
            ),
          ],
          const SizedBox(height: Sp.sm),
          _AddButton(
            key: const ValueKey('dcr-add'),
            label: full ? tl('بلغتَ الحدّ الأقصى: {0} قاعدة', [d.max]) : tl('قاعدة جديدة'),
            locked: !widget.canManage,
            enabled: !full && !_busy,
            onPressed: () => _edit(),
          ),
          const SizedBox(height: Sp.sm),
          if (d.rules.isEmpty)
            Padding(
              key: const ValueKey('dcr-empty'),
              padding: const EdgeInsets.symmetric(vertical: Sp.xl),
              child: Text(tl('لا توجد قواعد بعد'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
            )
          else
            for (final r in d.rules) ...[
              _RuleCard(
                rule: r,
                canManage: widget.canManage,
                busy: _busy,
                open: _open.contains(r.id),
                onToggle: (on) => _toggle(r, on),
                onEdit: () => _edit(r),
                onDelete: () => _delete(r),
                onLog: () => setState(() => _open.contains(r.id) ? _open.remove(r.id) : _open.add(r.id)),
              ),
              const SizedBox(height: Sp.sm),
            ],
        ],
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({super.key, required this.label, required this.locked, required this.enabled, required this.onPressed});
  final String label;
  final bool locked;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button));
    if (locked) {
      return OutlinedButton.icon(
        onPressed: () => showNoPermission(context, action: true),
        icon: const Icon(LucideIcons.lock300, size: 16),
        label: Text(label, maxLines: 2, textAlign: TextAlign.center),
        style: OutlinedButton.styleFrom(
          foregroundColor: LockedStyle.title,
          minimumSize: const Size.fromHeight(50),
          shape: shape,
          side: BorderSide(color: AppColors.border),
        ),
      );
    }
    return FilledButton.icon(
      onPressed: enabled ? onPressed : null,
      icon: const Icon(LucideIcons.calendarPlus300, size: 16),
      label: Text(label, maxLines: 2, textAlign: TextAlign.center),
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.brand,
        foregroundColor: AppColors.onBrand,
        minimumSize: const Size.fromHeight(50),
        shape: shape,
      ),
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({
    required this.rule,
    required this.canManage,
    required this.busy,
    required this.open,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.onLog,
  });
  final DcRule rule;
  final bool canManage;
  final bool busy;
  final bool open;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onLog;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = rule;
    final small = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5);
    final strong = small.copyWith(color: AppColors.textHi, fontWeight: FontWeight.w700);
    final title = r.name.isNotEmpty ? r.name : dcScheduleText(r.schedule);
    final String status;
    final Color statusColor;
    if (r.done) {
      status = tl('انتهت — عملت يوم {0}', [dcWhen(r.lastRunAtMs)]);
      statusColor = AppColors.textMid;
    } else if (!r.enabled) {
      status = tl('متوقّفة مؤقّتاً');
      statusColor = AppColors.warning;
    } else if (r.nextAtMs == null) {
      status = tl('لا موعد قادم');
      statusColor = AppColors.textMid;
    } else {
      status = tl('التشغيل القادم: {0}', [dcWhen(r.nextAtMs)]);
      statusColor = AppColors.brand;
    }
    final lock = !canManage;
    return Container(
      key: ValueKey('dcr-rule-${r.id}'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: Sp.x6,
                  runSpacing: Sp.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(title, key: ValueKey('dcr-title-${r.id}'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    ToneChip(label: r.auto ? tl('إيقافٌ تلقائيّ') : tl('يسألك أوّلاً'), tone: r.auto ? AppTone.danger : AppTone.info, dense: true),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              if (!r.done)
                Switch(
                  key: ValueKey('dcr-switch-${r.id}'),
                  value: r.enabled,
                  onChanged: busy ? null : (v) => lock ? showNoPermission(context, action: true) : onToggle(v),
                ),
            ],
          ),
          if (r.name.isNotEmpty) Text(tl('الموعد: {0}', [dcScheduleText(r.schedule)]), style: small),
          Text(tl('تشمل: {0}', [dcScopeText(r.scope)]), key: ValueKey('dcr-scope-${r.id}'), style: small),
          // «يسألك أوّل/تلقائي» بالشارة فوق — هنا التحذير وحده إن وُجد
          if (r.warnHours != null)
            Text(tl('رسالة تحذير للمشترك قبلها {0} — عبر واتساب وتلغرام والتطبيق', [dcWarnBefore(r.warnHours)]),
                key: ValueKey('dcr-warn-line-${r.id}'), style: small),
          const SizedBox(height: Sp.xxs),
          Text(status, key: ValueKey('dcr-status-${r.id}'), style: small.copyWith(color: statusColor, fontWeight: FontWeight.w700)),
          if (r.enabled && r.warnAtMs != null && !r.done) Text(tl('موعد رسالة التحذير: {0}', [dcWhen(r.warnAtMs)]), style: small),
          if (r.lastResult != null)
            Text(tl('آخر تشغيل: {0}', [dcRunText(r.lastResult!)]), key: ValueKey('dcr-last-${r.id}'), style: strong.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: Sp.xs),
          Wrap(
            spacing: Sp.xs,
            children: [
              TextButton.icon(
                key: ValueKey('dcr-edit-${r.id}'),
                onPressed: busy ? null : (lock ? () => showNoPermission(context, action: true) : onEdit),
                icon: Icon(lock ? LucideIcons.lock300 : LucideIcons.pencil300, size: 15),
                label: Text(tl('تعديل')),
                style: TextButton.styleFrom(foregroundColor: lock ? LockedStyle.title : AppColors.textMid),
              ),
              if (r.runs.isNotEmpty)
                TextButton.icon(
                  key: ValueKey('dcr-log-${r.id}'),
                  onPressed: onLog,
                  icon: Icon(open ? LucideIcons.chevronUp300 : LucideIcons.history300, size: 15),
                  label: Text(tl('السجلّ ({0})', [r.runs.length])),
                  style: TextButton.styleFrom(foregroundColor: AppColors.textMid),
                ),
              TextButton.icon(
                key: ValueKey('dcr-delete-${r.id}'),
                onPressed: busy ? null : (lock ? () => showNoPermission(context, action: true) : onDelete),
                icon: Icon(lock ? LucideIcons.lock300 : LucideIcons.trash2300, size: 15),
                label: Text(tl('حذف')),
                style: TextButton.styleFrom(foregroundColor: lock ? LockedStyle.title : AppColors.error),
              ),
            ],
          ),
          if (open)
            Container(
              key: ValueKey('dcr-runs-${r.id}'),
              margin: const EdgeInsets.only(top: Sp.xs),
              padding: const EdgeInsets.all(Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.surfaceSunken,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final x in r.runs)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Sp.xxs),
                      child: Text('${dcWhen(x.plannedAtMs ?? x.atMs)} — ${dcRunText(x)}', style: small),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────── ورقة القاعدة ───────────────────────────

/// ورقة القاعدة (جديدة أو تعديل): تُرجع القاعدة كما حُفظت عند الخادم، أو null إن تراجع.
Future<DcRule?> showDcRuleSheet(BuildContext context, {DcRule? initial, String? routeKey}) {
  return showAppSheet<DcRule>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcRuleSheet(initial: initial, routeKey: routeKey),
  );
}

/// خانة المبلغ: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، عشر خاناتٍ على الأكثر.
class _AmountFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var t = latinDigits(newValue.text).replaceAll(RegExp(r'[^0-9]'), '');
    if (t.length > 10) t = t.substring(0, 10);
    if (t == newValue.text) return newValue;
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

class DcRuleSheet extends StatefulWidget {
  const DcRuleSheet({super.key, this.initial, this.today, this.routeKey});
  final DcRule? initial;

  /// «كل الشركات»: شركة القسم (المعاينة والحفظ لها صراحةً)؛ null = المفتوحة.
  final String? routeKey;

  /// «اليوم» لمنتقي التاريخ (الاختبارات تثبّته).
  final DateTime? today;

  @override
  State<DcRuleSheet> createState() => _DcRuleSheetState();
}

class _DcRuleSheetState extends State<DcRuleSheet> {
  late final TextEditingController _name = TextEditingController(text: widget.initial?.name ?? '');
  late final TextEditingController _min = TextEditingController(text: _amountText(widget.initial?.scope.min));
  late final TextEditingController _max = TextEditingController(text: _amountText(widget.initial?.scope.max));
  late DcSchedule _s = widget.initial?.schedule ?? const DcSchedule(kind: DcRuleKind.weekdays, hour: 10, days: [6]);
  late Set<DcCat> _cats = {...?widget.initial?.scope.cats};
  late int? _age = widget.initial?.scope.minAgeDays;
  late String _mode = widget.initial?.mode ?? 'ask';
  late int? _warn = widget.initial == null ? 24 : widget.initial!.warnHours;
  DcRulePreview? _preview;
  String? _previewError;
  bool _previewBusy = false;
  Timer? _deb;
  int _pgen = 0;
  bool _busy = false;

  static String _amountText(num? v) => v == null ? '' : '${v.round()}';

  DcRuleScope get _scope => DcRuleScope(cats: _cats, min: dcParseAmount(_min.text), max: dcParseAmount(_max.text), minAgeDays: _age);

  bool get _complete => _s.complete && _cats.isNotEmpty && _scope.rangeOk;

  Map<String, dynamic> get _body => {
        'name': _name.text.trim(),
        'schedule': _s.toJson(),
        'scope': _scope.toJson(),
        'mode': _mode,
        'warn_hours': _warn,
      };

  @override
  void initState() {
    super.initState();
    if (_complete) _schedulePreview(now: true);
  }

  @override
  void dispose() {
    _deb?.cancel();
    _name.dispose();
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  void _schedulePreview({bool now = false}) {
    _deb?.cancel();
    if (!_complete) {
      setState(() {
        _preview = null;
        _previewError = null;
        _previewBusy = false;
      });
      return;
    }
    _deb = Timer(now ? Duration.zero : const Duration(milliseconds: 350), _runPreview);
  }

  Future<void> _runPreview() async {
    final gen = ++_pgen;
    if (mounted) setState(() => _previewBusy = true);
    final r = await dcAt(widget.routeKey, () => DebtCutoffRulesApi.preview(_body));
    if (!mounted || gen != _pgen) return;
    setState(() {
      _previewBusy = false;
      _preview = r.data;
      _previewError = r.ok ? null : r.message;
    });
  }

  void _setS(DcSchedule next) {
    setState(() => _s = next);
    _schedulePreview();
  }

  void _kind(DcRuleKind k) {
    if (k == _s.kind) return;
    final today = widget.today ?? DateTime.now();
    _setS(switch (k) {
      DcRuleKind.daily => DcSchedule(kind: k, hour: _s.hour),
      DcRuleKind.weekdays => DcSchedule(kind: k, hour: _s.hour, days: _s.days.isEmpty ? const [6] : _s.days),
      DcRuleKind.monthdays => DcSchedule(kind: k, hour: _s.hour, dates: _s.dates.isEmpty ? const [1] : _s.dates),
      DcRuleKind.range => DcSchedule(kind: k, hour: _s.hour, from: _s.from ?? 1, to: _s.to ?? 5),
      DcRuleKind.once => DcSchedule(kind: k, hour: _s.hour, date: _s.date ?? _iso(today.add(const Duration(days: 1)))),
    });
  }

  static String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void _flip(List<int> xs, int v, DcSchedule Function(List<int>) put) {
    final next = xs.contains(v) ? [...xs.where((x) => x != v)] : [...xs, v];
    next.sort();
    _setS(put(next));
  }

  Future<void> _pickDate() async {
    final today = widget.today ?? DateTime.now();
    final cur = _s.date != null ? DateTime.tryParse(_s.date!) : null;
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: cur != null && !cur.isBefore(first) ? cur : first,
      firstDate: first,
      lastDate: first.add(const Duration(days: 366)),
      helpText: tl('يوم التشغيل'),
    );
    if (picked != null && mounted) _setS(_s.copyWith(date: _iso(picked)));
  }

  Future<void> _save() async {
    if (_busy || !_complete) return;
    setState(() => _busy = true);
    final init = widget.initial;
    final body = _body;
    final r = await dcAt(widget.routeKey, () => init == null ? DebtCutoffRulesApi.create(body) : DebtCutoffRulesApi.update(init.id, body));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر حفظ القاعدة'), isError: true);
      return;
    }
    Navigator.of(context).pop(r.data);
  }

  Widget _chips<T>(String keyPrefix, List<(T, String)> items, bool Function(T) selected, void Function(T) onTap) => Wrap(
        spacing: Sp.xs,
        runSpacing: Sp.xs,
        children: [
          for (final (v, label) in items)
            DcDayChip(key: ValueKey('$keyPrefix-${v is Enum ? v.name : v}'), label: label, selected: selected(v), onTap: () => onTap(v)),
        ],
      );

  Widget _when() {
    final s = _s;
    final kindRow = _chips<DcRuleKind>('dcr-kind', [for (final k in DcRuleKind.values) (k, dcRuleKindLabel[k]!)], (k) => s.kind == k, _kind);
    final Widget detail = switch (s.kind) {
      DcRuleKind.daily => const SizedBox.shrink(),
      DcRuleKind.weekdays => _chips<int>('dcr-day', dcWeekdays, (d) => s.days.contains(d), (d) => _flip(s.days, d, (xs) => s.copyWith(days: xs))),
      DcRuleKind.monthdays => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _chips<int>('dcr-date', [for (var i = 1; i <= 31; i++) (i, '$i')], (d) => s.dates.contains(d), (d) => _flip(s.dates, d, (xs) => s.copyWith(dates: xs))),
            const SizedBox(height: Sp.x6),
            Text(tl('إن تجاوز التاريخ أيّام الشهر (كـ31 في شهرٍ من 30 يوماً) فالتشغيل في آخر يومٍ منه'),
                style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
          ],
        ),
      DcRuleKind.range => Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.x6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tl('كلّ يومٍ من'), style: AppType.muted(color: AppColors.textMid)),
            _DayDrop(key: const ValueKey('dcr-from'), value: s.from ?? 1, onChanged: (v) => _setS(s.copyWith(from: v))),
            Text(tl('إلى'), style: AppType.muted(color: AppColors.textMid)),
            _DayDrop(key: const ValueKey('dcr-to'), value: s.to ?? 5, onChanged: (v) => _setS(s.copyWith(to: v))),
            Text(tl('من كلّ شهر'), style: AppType.muted(color: AppColors.textMid)),
          ],
        ),
      DcRuleKind.once => Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const ValueKey('dcr-date-pick'),
            onPressed: _pickDate,
            icon: const Icon(LucideIcons.calendarDays300, size: 16),
            label: Text(s.date == null ? tl('اختر اليوم') : s.date!.replaceAll('-', '/'), textDirection: TextDirection.ltr),
          ),
        ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tl('موعد التشغيل'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        kindRow,
        if (s.kind != DcRuleKind.daily) ...[const SizedBox(height: Sp.sm), detail],
        if (s.kind == DcRuleKind.range && !s.complete)
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs),
            child: Text(tl('يجب أن يسبق «من» «إلى»'), key: const ValueKey('dcr-range-bad'), style: AppType.muted(color: AppColors.error).copyWith(fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: Sp.md),
        Text(tl('الساعة (بتوقيت بغداد)'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        _chips<int>('dcr-hour', [for (var h = dcRuleHourFrom; h <= dcRuleHourTo; h++) (h, dcHourLabel(h))], (h) => s.hour == h, (h) => _setS(s.copyWith(hour: h))),
      ],
    );
  }

  Widget _amountField(String key, String label, TextEditingController c) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: AppType.muted(color: AppColors.textMid)),
          const SizedBox(width: Sp.x6),
          SizedBox(
            width: 116,
            child: TextField(
              key: ValueKey(key),
              controller: c,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              inputFormatters: [_AmountFormatter()],
              onChanged: (_) => _schedulePreview(),
              style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                isDense: true,
                hintText: '—',
                filled: true,
                fillColor: AppColors.surface,
                contentPadding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.controlBorder)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.brand, width: 1.5)),
              ),
            ),
          ),
        ],
      );

  Widget _who() {
    final sc = _scope;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tl('أنواع الديون'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        _chips<DcCat>('dcr-cat', [for (final c in DcCat.values) (c, dcCatLabel[c]!)], _cats.contains, (c) {
          setState(() => _cats = _cats.contains(c) ? ({..._cats}..remove(c)) : {..._cats, c});
          _schedulePreview();
        }),
        if (_cats.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs),
            child: Text(tl('اختر نوعاً واحداً على الأقلّ'), key: const ValueKey('dcr-cats-bad'), style: AppType.muted(color: AppColors.textMid)),
          ),
        const SizedBox(height: Sp.md),
        Text(tl('مجموع ديونه من هذه الأنواع (اختياري)'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: Sp.md,
          runSpacing: Sp.x6,
          children: [
            _amountField('dcr-min', tl('من'), _min),
            _amountField('dcr-max', tl('إلى'), _max),
          ],
        ),
        if (!sc.rangeOk)
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs),
            child: Text(tl('الحدّ الأدنى أكبر من الحدّ الأعلى'), key: const ValueKey('dcr-amount-bad'), style: AppType.muted(color: AppColors.error).copyWith(fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: Sp.md),
        Text(tl('عمر أقدم دينٍ منها'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        _chips<int?>('dcr-age', [for (final a in dcRuleAgeChoices) (a, a == null ? tl('أيّ عمر') : tl('{0} فأكثر', [arDays(a)]))], (a) => _age == a, (a) {
          setState(() => _age = a);
          _schedulePreview();
        }),
      ],
    );
  }

  Widget _previewBox() {
    final p = _preview;
    final style = AppType.body(color: AppColors.textHi);
    final small = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5);
    Widget inner;
    if (!_complete) {
      inner = Text(tl('أكمل الاختيار لتظهر المعاينة'), style: small);
    } else if (p == null) {
      inner = Text(_previewBusy ? tl('جارٍ الحساب…') : (_previewError ?? tl('تعذّرت المعاينة')), style: small);
    } else {
      final ex = <String>[
        if (p.exempt > 0) tl('المستثنَين ({0})', [p.exempt]),
        if (p.mismatch > 0) tl('«راجع حسابه» ({0})', [p.mismatch]),
        if (p.disabled > 0) tl('الموقوفين مسبقاً ({0})', [p.disabled]),
        if (p.postponed > 0) tl('المؤجَّلين ({0})', [p.postponed]),
      ];
      inner = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _mode == 'auto' ? tl('لو عملت الآن، عدد من سيُوقَفون: {0}', [p.matched]) : tl('لو عملت الآن، عدد من سيصبحون «مستحقّين للإيقاف»: {0}', [p.matched]),
            key: const ValueKey('dcr-preview-count'),
            style: style.copyWith(fontWeight: FontWeight.w700),
          ),
          if (p.matched > 0) Text(tl('مجموع ديونهم من هذه الأنواع: {0}', [dcIqd(p.amount)]), style: small.copyWith(color: AppColors.error)),
          if (ex.isNotEmpty) Text(tl('لا تشمل: {0}', [ex.join(' · ')]), key: const ValueKey('dcr-preview-ex'), style: small),
          for (final h in p.sample.take(5)) Text('• ${h.who.title} — ${dcIqd(h.amount)}', style: small),
          if (p.matched > 5) Text(tl('و{0} آخرون', [p.matched - 5]), style: small),
          const SizedBox(height: Sp.xxs),
          if (p.nextRuns.isNotEmpty) Text(tl('أوّل تشغيل: {0}', [dcWhen(p.nextRuns.first)]), key: const ValueKey('dcr-preview-first'), style: small.copyWith(color: AppColors.brand, fontWeight: FontWeight.w700)),
          if (p.warnAtMs != null) Text(tl('موعد رسالة التحذير: {0}', [dcWhen(p.warnAtMs)]), style: small),
          if (p.timeProblem != null)
            Text(p.timeProblem!, key: const ValueKey('dcr-preview-time'), style: small.copyWith(color: AppColors.error, fontWeight: FontWeight.w700)),
          if (!p.masterEnabled) Text(tl('«إيقاف المدينين» متوقّفة — لن تعمل القاعدة حتى تشغّلها من الإعدادات'), style: small.copyWith(color: AppColors.warning)),
        ],
      );
    }
    return Container(
      key: const ValueKey('dcr-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: inner,
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final timeBad = _preview?.timeProblem != null;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.calendarClock300,
        title: widget.initial == null ? tl('قاعدة إيقافٍ مجدولة') : tl('تعديل القاعدة'),
        subtitle: tl('الموعد، ومن تشمل، وطريقة الإيقاف — مع معاينةٍ قبل الحفظ'),
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dcr-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (!_complete ? tl('أكمل القاعدة') : (timeBad ? tl('غيّر الموعد') : tl('حفظ القاعدة'))),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _complete && !timeBad,
        onPressed: _save,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // عنوانٌ يلتفّ (تسمية `SheetSection` سطرٌ واحد — تفيض على ٣٢٠ بخطّ ×1.2)
          Text(tl('اسم القاعدة (اختياري)'), style: AppType.label()),
          const SizedBox(height: Sp.x6),
          TextField(
            key: const ValueKey('dcr-name'),
            controller: _name,
            maxLength: 60,
            decoration: InputDecoration(hintText: tl('مثلاً: ديون التفعيل فوق 30 ألفاً'), counterText: ''),
          ),
          const SizedBox(height: Sp.lg),
          _when(),
          const SizedBox(height: Sp.lg),
          _who(),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('طريقة الإيقاف'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSegmented(
                  key: const ValueKey('dcr-mode'),
                  labels: [tl('يسألك أوّلاً'), tl('يوقف تلقائيّاً')],
                  selectedIndex: _mode == 'auto' ? 1 : 0,
                  onSelect: (i) => setState(() => _mode = i == 1 ? 'auto' : 'ask'),
                ),
                const SizedBox(height: Sp.x6),
                Text(
                  _mode == 'auto'
                      ? tl('في موعدها يوقفهم النظام تلقائيّاً ويُعلمك بذلك.')
                      : tl('في موعدها يظهرون في القائمة «مستحقّين للإيقاف» ويصلك إشعار، والقرار لك: إيقاف أو تأجيل.'),
                  style: AppType.muted(color: AppColors.textMid),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          Text(tl('رسالة تحذير للمشترك قبل التشغيل'), style: AppType.label()),
          const SizedBox(height: Sp.x6),
          _chips<int?>('dcr-warn', [for (final w in dcRuleWarnChoices) (w, dcWarnLabel(w))], (w) => _warn == w, (w) {
            setState(() => _warn = w);
            _schedulePreview();
          }),
          const SizedBox(height: Sp.x6),
          Text(
            tl('تُرسَل عبر كلّ القنوات المتاحة للمشترك معاً: واتساب وتلغرام والتطبيق. ولا تُرسَل ليلاً، بل تُقدَّم إلى آخر النهار الذي '
                'يسبقها، ولا تصل المستثنَين من «التذكيرات».'),
            key: const ValueKey('dcr-warn-note'),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
          ),
          const SizedBox(height: Sp.lg),
          _previewBox(),
        ],
      ),
    );
  }
}

class _DayDrop extends StatelessWidget {
  const _DayDrop({super.key, required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.controlBorder),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isDense: true,
          items: [for (var i = 1; i <= 31; i++) DropdownMenuItem(value: i, child: Text('$i'))],
          onChanged: (v) => v == null ? null : onChanged(v),
        ),
      ),
    );
  }
}
