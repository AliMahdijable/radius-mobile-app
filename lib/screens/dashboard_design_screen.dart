import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/dashboard_design_api.dart';
import '../api/view_scope_api.dart';
import '../models/dashboard.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'dashboard/widgets/subscribers_card.dart';
import 'desktop/desk_widgets.dart';
import 'main_traffic/main_traffic_store.dart' show MainTrafficStore;
import 'main_traffic/main_traffic_visibility.dart';
import '../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تصميم الرئيسيّة» (١٧ ديسمبر — المالك: «كل وكيل يصمم داشبورد خاص به … يخفي … الغير متصلين، بدون نت، يضيف … المعطل، المهمل،
/// الدائرة غير شكلها … وشلون راح تتعامل ويا موظفين الجوا»، ثمّ «تخليه بالاعدادات هو يسويها … ابدي بيه»).
///
/// في الإعدادات لا على الرئيسيّة. المدير: «رئيسيّتي» (الأقسام بترتيبها، حالات المشتركين بترتيبها، شكل الدائرة، الرصيد والديون،
/// فترة الإيرادات، تصاميم جاهزة، «إرجاع كما كانت») و«رئيسيّة الموظّفين» (مثل رئيسيّتي · تصميمٌ خاصٌّ بهم · كلّ موظّفٍ لنفسه).
/// الموظّف: يصمّم لنفسه حين يسمح مديره، وإلّا يرى رئيسيّته مقفلةً بسببها. يُحفظ على الخادم فيتبع الصفحة إلى الهاتف والحاسبة والموقع.
class DashboardDesignScreen extends StatefulWidget {
  const DashboardDesignScreen({super.key});

  @override
  State<DashboardDesignScreen> createState() => _DashboardDesignScreenState();
}

/// أرقامٌ للمعاينة وحدها (البطاقة الحقيقيّة بالرئيسيّة).
const _demo = SubscribersStats(
  total: 340,
  active: 254,
  online: 258,
  offline: 66,
  expired: 86,
  nearExpiry: 36,
  onlineNoPlan: 9,
  disabled: 16,
  neglected: 12,
  debtors: 41,
);

/// التصاميم الجاهزة: يبدأ منها الوكيل ويعدّل.
DashDesign _preset(String id) {
  final base = DashDesign.defaults();
  List<(String, bool)> statuses(List<String> on) => [
        for (final k in on) (k, true),
        for (final k in DashDesign.statusKeys)
          if (!on.contains(k)) (k, false),
      ];
  return switch (id) {
    'daily' => base.copyWith(statuses: statuses(['online', 'nonet', 'near', 'expired', 'offline']), shape: DashShape.connRing),
    'collect' => base.copyWith(
        statuses: statuses(['debtors', 'expired', 'disabled', 'neglected']),
        shape: DashShape.nums,
        sections: [
          for (final k in ['wallet', 'subscribers', 'traffic', 'revenue', 'packages', 'activities', 'wa_banner']) (k, true),
        ],
      ),
    _ => base,
  };
}

class _DashboardDesignScreenState extends State<DashboardDesignScreen> {
  bool _loading = true;
  bool _failed = false;
  bool _saving = false;
  DashDesignState? _st;
  int _tab = 0;

  /// «رئيسيّتي» (المدير: صفحته؛ الموظّف: لنفسه).
  DashDesign? _mine;

  /// تصميمه المحفوظ كما يراه هذا الجهاز: «حركة المرور» المخفيّة على الجهاز وحده تظهر مطفأةً هنا فيُرجّعها ([MainTrafficVisibility]).
  DashDesign? _mineSaved;

  /// «إرجاع الرئيسيّة كما كانت» ⇒ يُحفظ null.
  bool _mineReset = false;
  DashEmpMode _mode = DashEmpMode.same;
  DashDesign? _emps;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final (st, _) = await (DashboardDesignApi.load(), MainTrafficStore.loadHidden()).wait;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = st == null;
      if (st != null) _adopt(st);
    });
  }

  void _adopt(DashDesignState st) {
    _st = st;
    _mine = _mineSaved = MainTrafficVisibility.seen(st.design);
    _mineReset = false;
    _mode = st.employeesMode;
    _emps = st.employeesDesign ?? st.design;
  }

  bool get _mineDirty => _st != null && (_mineReset || _mine != _mineSaved);
  bool get _empsDirty => _st != null && (_mode != _st!.employeesMode || (_mode == DashEmpMode.custom && _emps != (_st!.employeesDesign ?? _st!.design)));
  bool get _dirty => _tab == 0 ? _mineDirty : _empsDirty;

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    setState(() => _saving = true);
    final forMine = _tab == 0;
    final sent = _mineReset ? null : _mine;
    final r = forMine ? await DashboardDesignApi.save(sent) : await DashboardDesignApi.saveEmployees(_mode, design: _emps, withDesign: _mode == DashEmpMode.custom);
    final saved = r.ok ? r.state : null;
    if (saved != null) {
      DashDesignStore.set(saved);
      // «حركة المرور» يحملها التصميم المحفوظ ⇒ لا مفتاح على الجهاز يخالفه
      if (forMine) await MainTrafficVisibility.saved(saved, on: sent?.sectionOn(DashDesign.traffic) ?? true);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved != null) {
        final keepTab = _tab;
        _adopt(saved);
        _tab = keepTab;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(r.ok ? tl('حُفظ — الرئيسيّة تغيّرت') : (r.message ?? tl('تعذّر الحفظ'))),
      backgroundColor: r.ok ? null : AppColors.errorFill,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final st = _st;
    final canSave = !_loading && !_failed && st != null && (!st.isEmployee || st.canEdit);
    final saveBtn = canSave
        ? TextButton(
            key: const ValueKey('dash-design-save'),
            onPressed: _dirty && !_saving ? _save : null,
            child: _saving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tl('حفظ'), style: AppType.label(color: _dirty ? AppColors.brand : AppColors.textLow).copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
          )
        : null;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        actions: [if (saveBtn != null) saveBtn],
        mobile: AppBar(
          backgroundColor: AppColors.bg,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(tl('تصميم الرئيسيّة'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [if (saveBtn != null) saveBtn],
        ),
      ),
      body: _loading
          ? LookLoading(child: Center(child: CircularProgressIndicator(color: AppColors.brand)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
                children: [
                  if (_failed || st == null)
                    _Note(icon: LucideIcons.triangleAlert300, text: tl('تعذّر جلب التصميم — اسحب للتحديث'), tone: AppColors.errorFill)
                  else if (st.isEmployee && !st.canEdit) ...[
                    // الموظّف بلا إذن: مقفلٌ بسببه، ورئيسيّته كما يراها
                    _Note(icon: LucideIcons.lock300, text: tl('تصميم الرئيسيّة يحدّده مديرك'), tone: AppColors.textMid),
                    const SizedBox(height: Sp.lg),
                    IgnorePointer(
                      child: SubscribersCard(stats: _demo, statuses: st.design.shownStatuses, shape: st.design.shape),
                    ),
                  ] else ...[
                    if (!st.isEmployee) ...[
                      _Segmented(
                        items: [tl('رئيسيّتي'), tl('رئيسيّة الموظّفين')],
                        selected: _tab,
                        onSelect: (i) => setState(() => _tab = i),
                      ),
                      const SizedBox(height: Sp.sm),
                    ],
                    if (_tab == 0 || st.isEmployee)
                      _DesignEditor(
                        key: const ValueKey('dash-design-mine'),
                        design: _mine!,
                        onChanged: (d) => setState(() {
                          _mine = d;
                          _mineReset = false;
                        }),
                        onReset: () => setState(() {
                          _mine = DashDesign.defaults();
                          _mineReset = true;
                        }),
                      )
                    else
                      _EmployeesTab(
                        mode: _mode,
                        design: _emps!,
                        onMode: (m) => setState(() => _mode = m),
                        onDesign: (d) => setState(() => _emps = d),
                      ),
                  ],
                ],
              ),
            ),
    );
  }
}

// ───────────────────────── المحرّر ─────────────────────────

class _DesignEditor extends StatelessWidget {
  const _DesignEditor({super.key, required this.design, required this.onChanged, this.onReset});
  final DashDesign design;
  final ValueChanged<DashDesign> onChanged;
  final VoidCallback? onReset;

  static const _cardSections = ['subscribers', 'traffic', 'wallet', 'revenue', 'packages', 'activities'];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final d = design;
    final cards = [
      for (final s in d.sections)
        if (_cardSections.contains(s.$1)) s
    ];
    final wa = d.sections.firstWhere((s) => s.$1 == 'wa_banner', orElse: () => ('wa_banner', true));
    List<(String, bool)> withCards(List<(String, bool)> next) => [...next, ...d.sections.where((s) => !_cardSections.contains(s.$1))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(tl('المعاينة'), hint: tl('تتغيّر مع كلّ اختيار')),
        IgnorePointer(child: SubscribersCard(stats: _demo, statuses: d.shownStatuses, shape: d.shape)),
        _Title(tl('الأقسام'), hint: tl('اسحب لترتيبها')),
        _ReorderBox(
          keyPrefix: 'dash-sec',
          items: [for (final s in cards) (s.$1, tl(dashSectionLabels[s.$1]?.title ?? s.$1), s.$2)],
          onReorder: (from, to) {
            final next = [...cards];
            next.insert(to, next.removeAt(from));
            onChanged(d.copyWith(sections: withCards(next)));
          },
          onToggle: (k) => onChanged(d.copyWith(sections: [for (final s in d.sections) s.$1 == k ? (k, !s.$2) : s])),
        ),
        const SizedBox(height: Sp.sm),
        _SwitchRow(
          key: const ValueKey('dash-wa'),
          label: tl('حالة الواتساب أعلى الرئيسيّة'),
          value: wa.$2,
          onChanged: (v) => onChanged(d.copyWith(sections: [for (final s in d.sections) s.$1 == 'wa_banner' ? ('wa_banner', v) : s])),
        ),
        _Title(tl('حالات المشتركين'), hint: tl('المختار يظهر بترتيبه')),
        _ReorderBox(
          keyPrefix: 'dash-st',
          items: [for (final s in d.statuses) (s.$1, dashStatusLabel(s.$1), s.$2)],
          onReorder: (from, to) {
            final next = [...d.statuses];
            next.insert(to, next.removeAt(from));
            onChanged(d.copyWith(statuses: next));
          },
          onToggle: (k) => onChanged(d.copyWith(statuses: [for (final s in d.statuses) s.$1 == k ? (k, !s.$2) : s])),
        ),
        _Title(tl('شكل الدائرة')),
        _ShapePicker(value: d.shape, onChanged: (v) => onChanged(d.copyWith(shape: v))),
        _Title(tl('الرصيد والديون')),
        _SwitchRow(
          key: const ValueKey('dash-wallet-balance'),
          label: tl('الرصيد'),
          value: d.walletBalance,
          onChanged: (v) => onChanged(d.copyWith(walletBalance: v)),
        ),
        const SizedBox(height: 6),
        _SwitchRow(
          key: const ValueKey('dash-wallet-debts'),
          label: tl('ديون المشتركين'),
          value: d.walletDebts,
          onChanged: (v) => onChanged(d.copyWith(walletDebts: v)),
        ),
        _Title(tl('الإيرادات تُفتح على')),
        _Segmented(
          items: [tl('اليوم'), tl('الأسبوع'), tl('الشهر')],
          selected: d.revenuePeriod.index,
          onSelect: (i) => onChanged(d.copyWith(revenuePeriod: DashPeriod.values[i])),
        ),
        _Title(tl('تصاميم جاهزة'), hint: tl('ابدأ من أحدها ثمّ عدّل')),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          for (final (id, label) in [('full', tl('الكامل')), ('daily', tl('المتابعة اليوميّة')), ('collect', tl('التحصيل'))])
            ActionChip(
              key: ValueKey('dash-preset-$id'),
              label: Text(label),
              onPressed: () => onChanged(_preset(id)),
            ),
        ]),
        if (onReset != null) ...[
          const SizedBox(height: Sp.xl),
          Center(
            child: TextButton.icon(
              key: const ValueKey('dash-reset'),
              onPressed: onReset,
              icon: Icon(LucideIcons.rotateCcw300, size: 16, color: AppColors.textMid),
              label: Text(tl('إرجاع الرئيسيّة كما كانت'), style: AppType.label(color: AppColors.textMid)),
            ),
          ),
        ],
      ],
    );
  }
}

class _EmployeesTab extends StatelessWidget {
  const _EmployeesTab({required this.mode, required this.design, required this.onMode, required this.onDesign});
  final DashEmpMode mode;
  final DashDesign design;
  final ValueChanged<DashEmpMode> onMode;
  final ValueChanged<DashDesign> onDesign;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final opts = [
      (DashEmpMode.same, tl('مثل رئيسيّتي'), tl('يرون تصميمك نفسه، وكلّ تغييرٍ تجريه يصلهم')),
      (DashEmpMode.custom, tl('تصميمٌ خاصٌّ بهم'), tl('تصمّم رئيسيّةً واحدة لكلّ موظّفيك من هنا')),
      (DashEmpMode.own, tl('كلّ موظّفٍ يصمّم لنفسه'), tl('يبدأ من تصميمك، ويغيّر لنفسه وحده')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(tl('ماذا يرى موظّفوك؟')),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: Look.decor(BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(R.card),
            border: Border.all(color: AppColors.border),
          )),
          // مادّةٌ شفّافة فوق الصندوق: أثر اللمس يُرسم عليها لا تحت لونه.
          child: Material(
            type: MaterialType.transparency,
            child: RadioGroup<DashEmpMode>(
              groupValue: mode,
              onChanged: (m) {
                if (m != null) onMode(m);
              },
              child: Column(children: [
                for (final (m, title, sub) in opts)
                  RadioListTile<DashEmpMode>(
                    key: ValueKey('dash-mode-${m.name}'),
                    value: m,
                    activeColor: AppColors.brand,
                    title: Text(title, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    subtitle: Text(sub, style: AppType.muted(color: AppColors.textMid)),
                  ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: Sp.md),
        _Note(
          icon: LucideIcons.shieldCheck300,
          text: tl('ما أخفيته عن الموظّف (الأعداد والديون والرصيد والأرباح) لا يظهر له بأيّ تصميم، والقسم الذي لا يملك صلاحيّته يبقى مقفلاً.'),
          tone: AppColors.textMid,
        ),
        if (mode == DashEmpMode.custom) ...[
          _Title(tl('تصميم رئيسيّتهم')),
          _DesignEditor(key: const ValueKey('dash-design-emps'), design: design, onChanged: onDesign),
        ],
      ],
    );
  }
}

// ───────────────────────── قطع ─────────────────────────

class _Title extends StatelessWidget {
  const _Title(this.text, {this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xs, Sp.xl, Sp.xs, Sp.sm),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: Sp.sm,
        children: [
          Text(text, style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
          if (hint != null) Text(hint!, style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5)),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, required this.tone});
  final IconData icon;
  final String text;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: tone),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(text, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 13, height: 1.5))),
      ]),
    );
  }
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.items, required this.selected, required this.onSelect});
  final List<String> items;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
      child: Row(children: [
        for (var i = 0; i < items.length; i++)
          Expanded(
            child: GestureDetector(
              key: ValueKey('dash-seg-${items[i]}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(i),
              child: Container(
                constraints: const BoxConstraints(minHeight: 38),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: i == selected
                    ? BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(R.md - 2),
                        border: Border.all(color: AppColors.border),
                      )
                    : null,
                child: Text(
                  items[i],
                  textAlign: TextAlign.center,
                  style: AppType.label(color: i == selected ? AppColors.textHi : AppColors.textMid).copyWith(fontSize: 13, fontWeight: i == selected ? FontWeight.w700 : FontWeight.w500),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // السطر كلّه يقلب المفتاح (لا المفتاح الصغير وحده).
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      child: Material(
        type: MaterialType.transparency,
        child: MergeSemantics(
          child: InkWell(
            onTap: () => onChanged(!value),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, 2, Sp.sm, 2),
              child: Row(children: [
                Expanded(child: Text(label, style: AppType.label(color: value ? AppColors.textHi : AppColors.textMid))),
                Switch(value: value, onChanged: onChanged, activeTrackColor: AppColors.brand),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// قائمةٌ تُرتَّب بالسحب من مقبضها، وكلّ عنصرٍ بخانة ظهوره.
class _ReorderBox extends StatelessWidget {
  const _ReorderBox({required this.keyPrefix, required this.items, required this.onReorder, required this.onToggle});
  final String keyPrefix;
  final List<(String, String, bool)> items;
  final void Function(int from, int to) onReorder;
  final ValueChanged<String> onToggle;

  static const double _row = 46;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: Look.decor(BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        type: MaterialType.transparency,
        child: ReorderableListView(
          shrinkWrap: true,
          primary: false,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: onReorder,
          proxyDecorator: (child, _, __) => Material(
            color: AppColors.card,
            elevation: 4,
            shadowColor: AppColors.scrim,
            borderRadius: BorderRadius.circular(R.md),
            child: child,
          ),
          children: [
            for (var i = 0; i < items.length; i++)
              SizedBox(
                key: ValueKey('$keyPrefix-${items[i].$1}'),
                height: _row,
                child: Row(children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: SizedBox(
                      width: 40,
                      height: _row,
                      child: Icon(LucideIcons.gripVertical300, size: 18, color: AppColors.textLow),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: () => onToggle(items[i].$1),
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            items[i].$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.label(color: items[i].$3 ? AppColors.textHi : AppColors.textMid).copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Checkbox(
                          key: ValueKey('$keyPrefix-${items[i].$1}-check'),
                          value: items[i].$3,
                          onChanged: (_) => onToggle(items[i].$1),
                          activeColor: AppColors.brand,
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShapePicker extends StatelessWidget {
  const _ShapePicker({required this.value, required this.onChanged});
  final DashShape value;
  final ValueChanged<DashShape> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final opts = [
      (DashShape.subRing, tl('حلقة الاشتراك'), LucideIcons.circleDashed300),
      (DashShape.connRing, tl('حلقة الاتّصال'), LucideIcons.wifi300),
      (DashShape.bar, tl('شريط'), LucideIcons.chartBarBig300),
      (DashShape.nums, tl('أرقام فقط'), LucideIcons.hash300),
    ];
    return LayoutBuilder(builder: (context, c) {
      // أربعة بصفٍّ ما اتّسعت (٨٠ لكلٍّ فأكثر)، وإلّا اثنان بصفّ — لا تسمية تُقصّ.
      final cols = c.maxWidth >= 4 * 80 + 3 * Sp.sm ? 4 : 2;
      final w = (c.maxWidth - (cols - 1) * Sp.sm) / cols;
      return Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
        for (final (shape, label, icon) in opts)
          SizedBox(
            width: w,
            child: GestureDetector(
              key: ValueKey('dash-shape-${shape.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(shape),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: Sp.md),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(R.md),
                  border: Border.all(color: shape == value ? AppColors.brand : AppColors.border, width: shape == value ? 1.5 : 1),
                ),
                child: Column(children: [
                  Icon(icon, size: 22, color: shape == value ? AppColors.brand : AppColors.textMid),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: AppType.label(color: shape == value ? AppColors.brand : AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ]),
              ),
            ),
          ),
      ]);
    });
  }
}
