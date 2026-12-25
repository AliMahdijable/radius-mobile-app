import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/broadcast_api.dart';
import '../core/util/amount_input.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'list_kit.dart';
import '../core/util/format.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// لوحة «تحديد المدينين» — مشتركةٌ بين «التبليغات» و«إرسال عام» تلغرام (٩ نوفمبر). عمر **أقدم دينٍ لم يُسدَّد** و/أو مبلغ الدين،
/// اختياريّان، والنتيجة من الخادم تحتهما (هو وحده يحسب العمر). الحقول (الأيّام والمبلغان) هنا؛ الفلتر نفسه عند الشاشة (onChanged)،
/// والحقول تُملأ منه كلّما بُنيت اللوحة من جديد أو غيّرته الشاشة — فما يُرى هو ما يُطبَّق.
/// «نحسب…» للحساب الكبير بنصّ الخادم (pendingText). المفاتيح كما كانت في التبليغات: debt-filter-panel · df-age-N · df-age-custom ·
/// df-min · df-max · debt-filter-result.
class DebtFilterPanel extends StatefulWidget {
  const DebtFilterPanel({
    super.key,
    required this.cap,
    required this.value,
    required this.onChanged,
    required this.busy,
    this.pendingText,
    this.error,
    this.preview,
    this.onRetry,
    this.noun = 'مديناً',
  });

  final DebtFilterCapability cap;
  final DebtFilter value;
  final ValueChanged<DebtFilter> onChanged;
  final bool busy;

  /// الحساب الكبير: ما قاله الخادم وهو يحسب في الخلفيّة.
  final String? pendingText;
  final String? error;
  final BroadcastPreview? preview;
  final VoidCallback? onRetry;

  /// «مديناً يطابقون» · «مربوطاً مديناً يطابقون» (تلغرام).
  final String noun;

  @override
  State<DebtFilterPanel> createState() => _DebtFilterPanelState();
}

class _DebtFilterPanelState extends State<DebtFilterPanel> {
  final _ageCtrl = TextEditingController();
  final _minCtrl = TextEditingController();
  final _maxCtrl = TextEditingController();
  bool _customAge = false;

  // «استثنِ من سدّد خلال» (٥ ديسمبر): المدّة والنسبة اليدويّتان، و«عرض المستثنين»
  final _paidCtrl = TextEditingController();
  final _pctCtrl = TextEditingController();
  bool _customPaid = false;
  bool _customPct = false;
  bool _showPaidOut = false;

  /// آخر ما أُرسل للشاشة — نقرتان قبل إعادة البناء تبنيان على الأحدث لا على القديم.
  late DebtFilter _cur;

  static List<(String, int?, int?)> get _ranges => _rangesTl.value;
  static final _rangesTl = TlMemo(() => <(String, int?, int?)>[
    (tl('حتى 25 ألف'), null, 25000),
    (tl('25 إلى 50 ألف'), 25000, 50000),
    (tl('50 إلى 100 ألف'), 50000, 100000),
    (tl('100 ألف فأكثر'), 100000, null),
  ]);

  @override
  void initState() {
    super.initState();
    _cur = widget.value;
    _fill(widget.value);
  }

  /// الحقول من الفلتر المطبَّق [f] — ما يُرى هو ما يُطبَّق (مراجعة 3.0.18): اللوحة تُبنى من جديد والفلتر باقٍ عند الشاشة (تبديل الفئة
  /// والعودة، السحب للتحديث، تمريرٌ أخرجها من القائمة الكسولة)، فكانت «من»/«إلى» تظهر فارغةً والعدّ والإرسال بمبلغها.
  void _fill(DebtFilter f) {
    _minCtrl.text = f.minAmount == null ? '' : AmountShorthand.format(f.minAmount!);
    _maxCtrl.text = f.maxAmount == null ? '' : AmountShorthand.format(f.maxAmount!);
    final d = f.minAgeDays;
    _customAge = d != null && !widget.cap.presets.contains(d);
    _ageCtrl.text = _customAge ? '$d' : '';
    final pd = f.paidWithinDays;
    _customPaid = pd != null && !widget.cap.paidPresets.contains(pd);
    _paidCtrl.text = _customPaid ? '$pd' : '';
    final pp = f.paidMinPct;
    _customPct = pp != null && !widget.cap.paidPctPresets.contains(pp);
    _pctCtrl.text = _customPct ? '$pp' : '';
  }

  @override
  void didUpdateWidget(covariant DebtFilterPanel old) {
    super.didUpdateWidget(old);
    // غيّرته الشاشة لا اللوحة (مسحٌ مثلاً) ⇒ الحقول منه؛ وما أرسلته اللوحة نفسها يعود كما هو فلا يُمسّ ما يكتبه المدير
    if (widget.value != _cur) {
      _cur = widget.value;
      _fill(widget.value);
    }
  }

  @override
  void dispose() {
    _ageCtrl.dispose();
    _minCtrl.dispose();
    _maxCtrl.dispose();
    _paidCtrl.dispose();
    _pctCtrl.dispose();
    super.dispose();
  }

  DebtFilter get _df => _cur;
  void _set(DebtFilter f) {
    _cur = f;
    widget.onChanged(f);
  }

  Widget _note(IconData icon, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.sm)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 14, color: AppColors.textMid),
            const SizedBox(width: 6),
            Expanded(child: Text(text, maxLines: 3, style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5))),
          ],
        ),
      );

  Widget _amountBox(TextEditingController c, String hint, bool min) => Expanded(
        child: SizedBox(
          height: H.search,
          child: TextField(
            key: ValueKey(min ? 'df-min' : 'df-max'),
            controller: c,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.end,
            onChanged: (_) {
              final v = AmountShorthand.parse(c.text);
              final f = AmountShorthand.format(v);
              if (f != c.text) c.value = TextEditingValue(text: f, selection: TextSelection.collapsed(offset: f.length));
              _set(min
                  ? _df.copyWith(minAmount: () => v > 0 || c.text.trim().isNotEmpty ? v : null)
                  : _df.copyWith(maxAmount: () => v > 0 ? v : null));
            },
            style: AppType.input(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: AppType.input(color: AppColors.textPlaceholder),
              suffixText: ' $kCurrencyCode',
              suffixStyle: AppType.micro(color: AppColors.textMid),
              filled: true,
              fillColor: AppColors.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: Sp.md),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.warning)),
            ),
          ),
        ),
      );

  void _setRange(int? min, int? max) {
    _minCtrl.text = min == null ? '' : AmountShorthand.format(min);
    _maxCtrl.text = max == null ? '' : AmountShorthand.format(max);
    _set(_df.copyWith(minAmount: () => min, maxAmount: () => max));
  }

  /// كلمات خيار المدّة: «اليوم» · «يومين» · «3 أيام» · «أسبوع» · «أسبوعين».
  static String _paidSpan(int d) => switch (d) {
        1 => tl('اليوم'),
        7 => tl('أسبوع'),
        14 => tl('أسبوعين'),
        _ => arDaysCount(d),
      };

  static String _pctLabel(int p) => switch (p) {
        25 => tl('ربع دينه'),
        50 => tl('نصف دينه'),
        _ => '$p%',
      };

  Widget _smallBox(Key key, TextEditingController c, String hint, int maxLen, ValueChanged<String> onChanged) => SizedBox(
        width: 96,
        height: H.search,
        child: TextField(
          key: key,
          controller: c,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(maxLen)],
          onChanged: onChanged,
          style: AppType.input(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            hintText: hint,
            filled: true,
            fillColor: AppColors.surface,
            contentPadding: EdgeInsets.zero,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
          ),
        ),
      );

  /// «استثنِ من سدّد خلال» — المدّة، ثمّ «بشرط سدّد على الأقلّ» حين تُختار، وسطرٌ يقول من يخرج.
  List<Widget> _paidSection(DebtFilterCapability cap) {
    final pd = _df.paidWithinDays;
    final pp = _df.paidMinPct;
    final pdPreset = pd != null && cap.paidPresets.contains(pd) && !_customPaid;
    final ppPreset = pp != null && cap.paidPctPresets.contains(pp) && !_customPct;
    return [
      const SizedBox(height: Sp.md),
      Text.rich(
        key: const ValueKey('df-paid-section'),
        TextSpan(children: [
          TextSpan(text: tl('استثنِ من سدّد خلال '), style: AppType.labelBold(color: AppColors.textBody)),
          TextSpan(text: tl('(سدّد جزءاً وبقي عليه دين)'), style: AppType.micro(color: AppColors.textMid)),
        ]),
      ),
      const SizedBox(height: Sp.sm),
      Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
        ListFilterChip(
          key: const ValueKey('df-paid-none'),
          label: tl('لا'),
          tone: ListTone.warning,
          active: pd == null && !_customPaid,
          onTap: () {
            setState(() {
              _customPaid = false;
              _customPct = false;
            });
            _set(_df.copyWith(paidWithinDays: () => null, paidMinPct: () => null));
          },
        ),
        for (final d in cap.paidPresets)
          ListFilterChip(
            key: ValueKey('df-paid-$d'),
            label: _paidSpan(d),
            tone: ListTone.warning,
            active: pdPreset && pd == d,
            onTap: () {
              setState(() => _customPaid = false);
              _set(_df.copyWith(paidWithinDays: () => d));
            },
          ),
        ListFilterChip(
          key: const ValueKey('df-paid-other'),
          label: tl('مدّة أخرى'),
          tone: ListTone.warning,
          active: _customPaid,
          onTap: () => setState(() {
            _customPaid = true;
            _paidCtrl.text = pd?.toString() ?? '';
          }),
        ),
      ]),
      if (_customPaid) ...[
        const SizedBox(height: Sp.sm),
        Row(children: [
          _smallBox(const ValueKey('df-paid-custom'), _paidCtrl, '5', 2, (t) {
            final v = int.tryParse(t);
            _set(_df.copyWith(paidWithinDays: () => v, paidMinPct: () => v == null ? null : _df.paidMinPct));
          }),
          const SizedBox(width: Sp.sm),
          Flexible(child: Text(tl('يوماً (حتى {0})', [cap.maxPaidDays]), maxLines: 2, style: AppType.body(color: AppColors.textMid))),
        ]),
      ],
      if (pd != null) ...[
        const SizedBox(height: Sp.sm),
        Container(
          padding: const EdgeInsetsDirectional.only(start: Sp.sm),
          decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: AppColors.warningSoftBorder, width: 2))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tl('بشرط سدّد على الأقلّ'), style: AppType.labelBold(color: AppColors.textBody)),
            const SizedBox(height: Sp.x6),
            Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
              ListFilterChip(
                key: const ValueKey('df-pct-any'),
                label: tl('أيّ مبلغ'),
                tone: ListTone.warning,
                active: pp == null && !_customPct,
                onTap: () {
                  setState(() => _customPct = false);
                  _set(_df.copyWith(paidMinPct: () => null));
                },
              ),
              for (final p in cap.paidPctPresets)
                ListFilterChip(
                  key: ValueKey('df-pct-$p'),
                  label: _pctLabel(p),
                  tone: ListTone.warning,
                  active: ppPreset && pp == p,
                  onTap: () {
                    setState(() => _customPct = false);
                    _set(_df.copyWith(paidMinPct: () => p));
                  },
                ),
              ListFilterChip(
                key: const ValueKey('df-pct-other'),
                label: tl('نسبة أخرى'),
                tone: ListTone.warning,
                active: _customPct,
                onTap: () => setState(() {
                  _customPct = true;
                  _pctCtrl.text = pp?.toString() ?? '';
                }),
              ),
            ]),
            if (_customPct) ...[
              const SizedBox(height: Sp.sm),
              Row(children: [
                _smallBox(const ValueKey('df-pct-custom'), _pctCtrl, '30', 3, (t) => _set(_df.copyWith(paidMinPct: () => int.tryParse(t)))),
                const SizedBox(width: Sp.sm),
                Flexible(child: Text(tl('% من دينه فأكثر'), maxLines: 2, style: AppType.body(color: AppColors.textMid))),
              ]),
            ],
            const SizedBox(height: Sp.x6),
            Text(
              pp != null
                  ? tl('يخرج من {0} — ومن سدّد أقلّ يصله التذكير', [DebtFilter.paidPhrase(pd, pp)])
                  : tl('يخرج من {0} — والباقون يصلهم التذكير', [DebtFilter.paidPhrase(pd, pp)]),
              key: const ValueKey('df-paid-hint'),
              style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5),
            ),
          ]),
        ),
      ],
    ];
  }

  /// يوم بغداد للدفعة (UTC+3 بلا توقيتٍ صيفيّ).
  static String _day(DateTime? at) {
    if (at == null) return '';
    final b = at.toUtc().add(const Duration(hours: 3));
    String two(int v) => v.toString().padLeft(2, '0');
    // معزولٌ LTR: بعد حرفٍ عربيّ تصير أرقامه «عربيّة» والشرطة لا تجمعها فيُقلب التاريخ (05-12-2026).
    return '\u2066${b.year}-${two(b.month)}-${two(b.day)}\u2069';
  }

  /// «عرض المستثنين»: الاسم، ما سدّده ونسبته ويومه، والباقي — الأحدث دفعاً أوّلاً.
  Widget _paidOutList(BroadcastPreview pv) {
    return Container(
      key: const ValueKey('df-paid-out-list'),
      margin: const EdgeInsets.only(top: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(children: [
        for (var i = 0; i < pv.paidList.length; i++) ...[
          if (i > 0) Divider(height: 1, color: AppColors.border),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(pv.paidList[i].name ?? pv.paidList[i].username,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
                  Text(
                    [
                      tl('سدّد {0} ({1}%)', [formatIQD(pv.paidList[i].paid), pv.paidList[i].pct]),
                      if (pv.paidList[i].at != null) _day(pv.paidList[i].at),
                    ].join(' · '),
                    maxLines: 2,
                    style: AppType.micro(color: AppColors.success),
                  ),
                ]),
              ),
              const SizedBox(width: Sp.sm),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(formatIQD(pv.paidList[i].debt), style: AppType.bodyStrong(color: AppColors.warningOnSoft)),
                Text(tl('باقي'), style: AppType.micro(color: AppColors.textMid)),
              ]),
            ]),
          ),
        ],
        if (pv.paidListTruncated)
          Padding(
            padding: const EdgeInsets.all(Sp.sm),
            child: Text(tl('تُعرض أحدث {0} من {1}', [pv.paidList.length, pv.paidOut]), style: AppType.micro(color: AppColors.textMid)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cap = widget.cap;
    final problem = _df.problem(maxAgeDays: cap.maxAgeDays, maxPaidDays: cap.maxPaidDays);
    final ageIsPreset = _df.minAgeDays != null && cap.presets.contains(_df.minAgeDays) && !_customAge;
    final pv = widget.preview;
    return Container(
      key: const ValueKey('debt-filter-panel'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.warningSoftBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.warningSoftBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const ListIconBox(icon: LucideIcons.funnel300, tone: ListTone.warning, size: 30),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tl('تحديد المدينين (اختياري)'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.cardTitle(color: AppColors.textHi)),
                Text(cap.paid ? tl('بعمر الدين أو بمبلغه، واستثنِ من سدّد مؤخّراً') : tl('بعمر الدين، أو بمبلغه، أو بالاثنين'),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
            if (_df.active)
              TextButton(
                onPressed: () {
                  _ageCtrl.clear();
                  _minCtrl.clear();
                  _maxCtrl.clear();
                  _paidCtrl.clear();
                  _pctCtrl.clear();
                  setState(() {
                    _customAge = false;
                    _customPaid = false;
                    _customPct = false;
                  });
                  _set(DebtFilter.none);
                },
                child: Text(tl('مسح'), style: AppType.labelBold(color: AppColors.brand)),
              ),
          ]),
          const SizedBox(height: Sp.md),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: tl('عمر الدين '), style: AppType.labelBold(color: AppColors.textBody)),
              TextSpan(text: tl('(أقدم دين لم يُسدَّد)'), style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          const SizedBox(height: Sp.sm),
          if (cap.age) ...[
            Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
              ListFilterChip(
                label: tl('أيّ عمر'),
                tone: ListTone.warning,
                active: _df.minAgeDays == null && !_customAge,
                onTap: () {
                  setState(() => _customAge = false);
                  _set(_df.copyWith(minAgeDays: () => null));
                },
              ),
              for (final d in cap.presets)
                ListFilterChip(
                  key: ValueKey('df-age-$d'),
                  label: arDaysCount(d),
                  tone: ListTone.warning,
                  active: ageIsPreset && _df.minAgeDays == d,
                  onTap: () {
                    setState(() => _customAge = false);
                    _set(_df.copyWith(minAgeDays: () => d));
                  },
                ),
              ListFilterChip(
                label: tl('مدّة أخرى'),
                tone: ListTone.warning,
                active: _customAge,
                // الصندوق يبدأ بالعمر المطبَّق الآن (شريحةٌ أو ما كُتب قبلها) — لا فارغاً والفلتر بعمرٍ آخر
                onTap: () => setState(() {
                  _customAge = true;
                  _ageCtrl.text = _df.minAgeDays?.toString() ?? '';
                }),
              ),
            ]),
            if (_customAge) ...[
              const SizedBox(height: Sp.sm),
              Row(children: [
                SizedBox(
                  width: 96,
                  height: H.search,
                  child: TextField(
                    key: const ValueKey('df-age-custom'),
                    controller: _ageCtrl,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                    onChanged: (t) => _set(_df.copyWith(minAgeDays: () => int.tryParse(t))),
                    style: AppType.input(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      hintText: '45',
                      filled: true,
                      fillColor: AppColors.surface,
                      contentPadding: EdgeInsets.zero,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
                    ),
                  ),
                ),
                const SizedBox(width: Sp.sm),
                Text(tl('يوماً فأكثر'), style: AppType.body(color: AppColors.textMid)),
              ]),
            ] else if (_df.minAgeDays != null) ...[
              const SizedBox(height: Sp.xs),
              Text(tl('من عمر أقدم دينٍ لم يسدّده {0} فأكثر، ومن عليه «دين قديم»', [arDaysCount(_df.minAgeDays!)]),
                  style: AppType.micro(color: AppColors.textMid)),
            ],
          ] else
            _note(LucideIcons.info300, cap.ageNote ?? tl('عمر الدين غير متاحٍ لهذه الشركة — حدّد بالمبلغ')),
          const SizedBox(height: Sp.md),
          Text(tl('مبلغ الدين'), style: AppType.labelBold(color: AppColors.textBody)),
          const SizedBox(height: Sp.sm),
          // بلا فاصل «إلى» بين الصندوقين: التلميحان «من»/«إلى» يكفيان، والعرض كلّه للرقم (٣٢٠ لا يلتصق «د.ع» به)
          Row(children: [
            _amountBox(_minCtrl, tl('من'), true),
            const SizedBox(width: Sp.sm),
            _amountBox(_maxCtrl, tl('إلى'), false),
          ]),
          const SizedBox(height: Sp.sm),
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
            for (final r in _ranges)
              ListFilterChip(
                label: r.$1,
                tone: ListTone.warning,
                active: _df.minAmount == r.$2 && _df.maxAmount == r.$3,
                onTap: () => _setRange(r.$2, r.$3),
              ),
          ]),
          if (cap.paid) ..._paidSection(cap),
          if (_df.active) ...[
            const SizedBox(height: Sp.md),
            Container(
              key: const ValueKey('debt-filter-result'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
              decoration: Look.decor(BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppColors.border),
              )),
              child: problem != null
                  ? Text(problem, style: AppType.labelBold(color: AppColors.error))
                  : widget.error != null
                      ? Row(children: [
                          Expanded(child: Text(widget.error!, maxLines: 3, style: AppType.micro(color: AppColors.error))),
                          if (widget.onRetry != null)
                            TextButton(onPressed: widget.onRetry, child: Text(tl('إعادة'), style: AppType.labelBold(color: AppColors.brand))),
                        ])
                      : widget.busy || pv == null
                          ? Row(key: ValueKey(widget.pendingText != null ? 'debt-filter-pending' : 'debt-filter-busy'), children: [
                              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                              const SizedBox(width: Sp.sm),
                              Expanded(
                                child: Text(widget.pendingText ?? tl('يحسب من يطابق…'), style: AppType.micro(color: AppColors.textMid)),
                              ),
                            ])
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text.rich(TextSpan(children: [
                                TextSpan(text: '${pv.audience}', style: AppType.statValue(color: AppColors.warningOnSoft)),
                                TextSpan(text: tl(' {0} يطابقون', [widget.noun]), style: AppType.body(color: AppColors.textMid)),
                              ])),
                              if (pv.count != pv.audience || pv.legacy > 0 || pv.unknownAge > 0 || pv.notFound > 0)
                                Text(
                                  [
                                    if (pv.count != pv.audience) tl('سيصل {0}', [pv.count]),
                                    if (pv.legacy > 0) tl('{0} دين قديم', [pv.legacy]),
                                    if (pv.unknownAge > 0) tl('{0} بلا عمر معروف (لم يُشملوا)', [pv.unknownAge]),
                                    if (pv.notFound > 0) tl('{0} غير موجودين (لم يُشملوا)', [pv.notFound]),
                                  ].join(' · '),
                                  style: AppType.micro(color: AppColors.textMid),
                                ),
                              if (pv.paidOut > 0)
                                TextButton(
                                  key: const ValueKey('df-paid-out-toggle'),
                                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                  onPressed: () => setState(() => _showPaidOut = !_showPaidOut),
                                  child: Text(
                                    tl('استُثني {0} سدّدوا مؤخّراً — {1}', [pv.paidOut, _showPaidOut ? tl('إخفاء') : tl('عرض المستثنين')]),
                                    maxLines: 2,
                                    style: AppType.labelBold(color: AppColors.success),
                                  ),
                                ),
                              if (pv.paidOut > 0 && _showPaidOut && pv.paidList.isNotEmpty) _paidOutList(pv),
                            ]),
            ),
          ],
        ],
      ),
    );
  }
}
