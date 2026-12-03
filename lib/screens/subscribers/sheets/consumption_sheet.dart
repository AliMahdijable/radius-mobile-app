import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../models/merged_company.dart';
import '../../../services/merged_mode.dart';
import '../../../services/provider_service.dart';
import '../../../api/traffic_api.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/util/bytes_format.dart';
import '../../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// استهلاك المشترك — يوميّ عبر أيّام الشهر، أو شهريّ عبر شهور السنة.
///
/// 🔬 المصدر: `GET /api/v2/subscribers/:id/traffic` الذي يغلّف
/// `user/traffic` في SAS4 (اكتُشف 2026-09-01 بفكّ حمولة من واجهته —
/// الحقل `report_type` غير موثَّق وبدونه يُرجع 500 صامتاً).
///
/// ⚠️ وأصلح هذا الشيت عطلاً صامتاً عاش منذ 2026-07-13: كان يعرض
/// «تحميل اليوم» و«رفع اليوم» من `daily_traffic_details.upload/download`
/// — وهما **غير موجودين** في ردّ SAS4 (يرسل `{user_id, traffic}` فقط).
/// فكانت البلاطتان تعرضان صفراً دائماً تحت إجماليٍّ صحيح. التفصيل
/// الحقيقيّ يأتي الآن من `rx`/`tx` لكلّ خانة.
Future<void> showConsumptionSheet(BuildContext context, Subscriber sub) {
  return showAppSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    builder: (_) => _ConsumptionSheet(sub: sub),
  );
}

/// وحدة موحَّدة للرسم كلّه، مشتقّة من أعلى عمود.
///
/// 🐛 بلاغ 2026-09-01: «القيم ليش بس أرقام بدون وحدات — شمعرّفه هو
/// كيغا ميغا كيلو بايت تيرا؟». كنتُ أقصّ الوحدة لتوفير العرض، فصار
/// الرقم بلا معنى.
///
/// ⚠️ ولا تُكتب الوحدة على كلّ عمود: ثلاثة أحرف إضافيّة في عمودٍ عرضه
/// 27 نقطة تُقصّ. والأهمّ أنّ وحدةً لكلّ عمود تُفسد المقارنة نفسها —
/// «500M» و«20G» رقمان لا يُقارَنان بالنظر رغم أنّ العمودين يُقارَنان.
///
/// فالوحدة واحدة للرسم كلّه، تُشتقّ من الأعلى وتُعلَن مرّة فوقه.
///
/// الوحدات بـ1024 كبقيّة التطبيق والويب (تفاصيل المشترك، قائمة الاستهلاك،
/// تقرير الجلسات) وتطبيق MyServices للمشترك — فيرى الوكيل ومشتركه الرقم نفسه.
({int div, String name}) _unitFor(int peak) {
  // الوحدة تكبر وحدها حتى TB وPB (bytes_format.dart)
  final s = scaleBytes(peak);
  return (div: s.div.toInt(), name: s.unit);
}

/// فاصلة الآلاف. `4896` تُقرأ ببطء و`4,896` تُقرأ بلمحة — والفرق
/// يتضاعف مع الأرقام التي تتجاوز الألف، وهي الأشيع هنا.
/// (طلب المستخدم 2026-09-01)
String _group(String n) {
  final dot = n.indexOf('.');
  final head = dot < 0 ? n : n.substring(0, dot);
  final tail = dot < 0 ? '' : n.substring(dot);
  final buf = StringBuffer();
  for (var i = 0; i < head.length; i++) {
    if (i > 0 && (head.length - i) % 3 == 0) buf.write(',');
    buf.write(head[i]);
  }
  return buf.toString() + tail;
}

/// رقم العمود بالوحدة الموحَّدة — بلا كسورٍ لا تُقرأ في عمودٍ ضيّق.
String _scaled(int bytes, int div) {
  if (bytes <= 0) return '';
  final v = bytes / div;
  if (v >= 10) return _group(v.toStringAsFixed(0));
  if (v >= 1) return v.toStringAsFixed(1);
  return v.toStringAsFixed(2);
}

/// منفذان للاختبار — الدالّتان خاصّتان لأنّهما تفصيل عرض، لكنّ
/// اختيار الوحدة منطقٌ يستحقّ حارساً.
({int div, String name}) unitForTest(int peak) => _unitFor(peak);

/// «شهريّ» (٢٩ نوفمبر — المالك: «القيم تصير مطابقة للكارت… مو مجموع سنوي» ثمّ «رقم شهر بالاجنبي»): المربّعات لشهرٍ واحد —
/// الشهر الجاري لسنته الجارية (يطابق «الشهر» بكرت القائمة)، وإلّا آخر شهرٍ فيه استهلاك (وإلّا آخر خانة) — والنقر على عمودٍ يبدّله.
int? monthFocusFor(TrafficReport? report, DateTime now) {
  if (report == null || report.buckets.isEmpty) return null;
  if (report.year == now.year && report.buckets.any((b) => b.index == now.month)) return now.month;
  final withData = report.buckets.where((b) => b.total > 0);
  return withData.isEmpty ? report.buckets.last.index : withData.last.index;
}
String scaledForTest(int bytes, int div) => _scaled(bytes, div);
String groupForTest(String n) => _group(n);

String fmtBytes(int b) {
  if (b <= 0) return '0';
  // الوحدة من الدالّة الموحّدة (حتى TB وPB)، والشكل كما كان: GB فصاعداً بمنزلةٍ تحت العشرة، وما دونها أعدادٌ صحيحة
  final s = scaleBytes(b);
  if (s.index >= 3) return '${_group(s.value.toStringAsFixed(s.value >= 10 ? 0 : 1))} ${s.unit}';
  return '${_group(s.value.toStringAsFixed(0))} ${s.unit}';
}

class _ConsumptionSheet extends StatefulWidget {
  const _ConsumptionSheet({required this.sub});
  final Subscriber sub;

  @override
  State<_ConsumptionSheet> createState() => _ConsumptionSheetState();
}

class _ConsumptionSheetState extends State<_ConsumptionSheet> {
  late int _year = DateTime.now().year;
  late int _month = DateTime.now().month;
  String _type = 'daily';
  TrafficReport? _report;
  String? _error;
  bool _loading = true;
  /// «شهريّ»: الشهر الذي تعرضه المربّعات (رقم الخانة) — [monthFocusFor] عند كلّ تحميل، والنقر على عمودٍ يبدّله.
  int? _focus;

  TrafficBucket? get _focusBucket {
    final f = _focus;
    if (_type != 'monthly' || f == null) return null;
    for (final b in _report?.buckets ?? const <TrafficBucket>[]) {
      if (b.index == f) return b;
    }
    return null;
  }

  /// شركةٌ مُضافة (نبض، AccessGate…): مزوّدها يعطي مجاميع لا تفصيلاً يوميّاً — الشهر (واليوم وأمس للشهر الجاري) بلا أعمدة.
  /// «كل الشركات» (٢١ نوفمبر): بمزوّد **شركة الصفّ** لا الجلسة — مجاميع المُضافة موجَّهةٌ لها (subscribers-usage)، والتفصيل
  /// لساسٍ وايرث لنك (subscriber-traffic، الخادم 1af5be0).
  bool get _totalsOnly {
    final c = MergedMode.companyOf(widget.sub.companyKey);
    if (c != null) return c.provider == MergedProvider.kit;
    return ProviderService.isKit && widget.sub.companyKey == null;
  }
  ({int? today, int? month, int? yesterday})? _totals;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.sub.idx;
    if (id == null || id.isEmpty) {
      setState(() {
        _loading = false;
        _error = tl('لا معرّف لهذا المشترك');
      });
      return;
    }
    // «كل الشركات» (٢١ نوفمبر): الاستهلاك موجَّهٌ لشركة المشترك ([MergedOps.run]) — بلا مفتاح كما كان.
    setState(() {
      _loading = true;
      _error = null;
    });
    if (_totalsOnly) {
      final t = await MergedOps.run(
          widget.sub, () => TrafficApi.usageTotals(subscriberId: id, month: _month, year: _year));
      if (!mounted) return;
      setState(() {
        _totals = t.error == null ? (today: t.today, month: t.month, yesterday: t.yesterday) : null;
        _error = t.error;
        _loading = false;
      });
      return;
    }
    final r = await MergedOps.run(
      widget.sub,
      () => TrafficApi.fetch(
        subscriberId: id,
        type: _type,
        month: _month,
        year: _year,
      ),
    );
    if (!mounted) return;
    setState(() {
      _report = r.report;
      _error = r.error;
      _loading = false;
      _focus = _type == 'monthly' ? monthFocusFor(r.report, DateTime.now()) : null;
    });
  }

  void _switch(String t) {
    if (t == _type) return;
    setState(() => _type = t);
    _load();
  }

  void _shift(int delta) {
    setState(() {
      if (_type == 'monthly') {
        _year += delta;
      } else {
        var m = _month + delta;
        var y = _year;
        if (m < 1) {
          m = 12;
          y--;
        } else if (m > 12) {
          m = 1;
          y++;
        }
        _month = m;
        _year = y;
      }
    });
    _load();
  }

  String get _periodLabel =>
      _type == 'monthly' ? '$_year' : '$_year-$_month';

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.activity300,
        title: tl('الاستهلاك'),
        subtitle: Sees.nameOf(widget.sub.fullName, widget.sub.username),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // الشركة المُضافة: شهرٌ بشهر وحده (لا «يوميّ/شهريّ» — لا تفصيل عند مزوّدها).
          if (!_totalsOnly) ...[
            _TypeToggle(type: _type, onChanged: _switch),
            const SizedBox(height: Sp.md),
          ],
          _PeriodBar(
            label: _periodLabel,
            onPrev: () => _shift(-1),
            // لا تقدّم إلى مستقبلٍ لا بيانات فيه.
            onNext: _isCurrentPeriod ? null : () => _shift(1),
          ),
          const SizedBox(height: Sp.md),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Sp.huge),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            _Notice(icon: LucideIcons.triangleAlert300, text: _error!)
          else if (_totalsOnly)
            _KitTotals(
              totals: _totals,
              current: _isCurrentPeriod,
              name: ProviderService.label,
            )
          else if (_report == null || _report!.isEmpty)
            _Notice(
              icon: LucideIcons.inbox300,
              text: tl('لا استهلاك مسجَّل في هذه المدّة'),
            )
          else ...[
            if (_focusBucket != null) ...[
              _FocusLabel(month: _focus!, canPick: _report!.buckets.where((b) => b.total > 0).length > 1),
              const SizedBox(height: Sp.sm),
            ],
            _Totals(report: _report!, focus: _focusBucket),
            const SizedBox(height: Sp.md),
            _Bars(
              report: _report!,
              type: _type,
              selected: _focusBucket?.index,
              onPick: _type == 'monthly' ? (i) => setState(() => _focus = i) : null,
            ),
          ],
        ],
      ),
    );
  }

  bool get _isCurrentPeriod {
    final now = DateTime.now();
    if (_type == 'monthly') return _year >= now.year;
    return _year > now.year || (_year == now.year && _month >= now.month);
  }
}

/// مجاميع الشركة المُضافة: «هذا الشهر» (واليوم وأمس للشهر الجاري) — المجهول «—» لا صفر، وسطرٌ يقول لماذا لا أعمدة.
class _KitTotals extends StatelessWidget {
  const _KitTotals({required this.totals, required this.current, required this.name});
  final ({int? today, int? month, int? yesterday})? totals;
  final bool current;
  final String name;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final t = totals;
    String v(int? b) => b == null ? '—' : fmtBytes(b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _tile(current ? tl('هذا الشهر') : tl('الشهر'), v(t?.month), AppColors.brand)),
            if (current) ...[
              const SizedBox(width: Sp.sm),
              Expanded(child: _tile(tl('اليوم'), v(t?.today), AppColors.success)),
              if (t?.yesterday != null) ...[
                const SizedBox(width: Sp.sm),
                Expanded(child: _tile(tl('أمس'), v(t?.yesterday), AppColors.info)),
              ],
            ],
          ],
        ),
        const SizedBox(height: Sp.md),
        Text(
          tl('التفصيل اليوميّ غير متاح عند {0} — هذه مجاميعه', [name]),
          textAlign: TextAlign.center,
          style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.4),
        ),
        const SizedBox(height: Sp.sm),
      ],
    );
  }

  Widget _tile(String label, String value, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.borderSoft),
        ),
        child: Column(
          children: [
            Text(label, style: AppType.micro(color: AppColors.textMid)),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.cardTitleBold(color: c),
            ),
          ],
        ),
      );
}

class _TypeToggle extends StatelessWidget {
  const _TypeToggle({required this.type, required this.onChanged});
  final String type;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Row(
      children: [
        for (final e in [('daily', tl('يوميّ')), ('monthly', tl('شهريّ'))]) ...[
          if (e.$1 != 'daily') const SizedBox(width: Sp.sm),
          Expanded(
            child: InkWell(
              onTap: () => onChanged(e.$1),
              borderRadius: BorderRadius.circular(R.md),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                alignment: Alignment.center,
                decoration: Look.decor(BoxDecoration(
                  color: type == e.$1 ? AppColors.brand : AppColors.surface,
                  borderRadius: BorderRadius.circular(R.md),
                  border: Border.all(
                    color: type == e.$1 ? AppColors.brand : AppColors.controlBorder,
                  ),
                )),
                child: Text(
                  e.$2,
                  style: AppType.bodyStrong(
                    color: type == e.$1 ? AppColors.onBrand : AppColors.textBody,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PeriodBar extends StatelessWidget {
  const _PeriodBar({
    required this.label,
    required this.onPrev,
    required this.onNext,
  });
  final String label;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Row(
      children: [
        IconButton(
          onPressed: onPrev,
          icon: Icon(LucideIcons.chevronRight300, size: 18, color: AppColors.textMid),
        ),
        Expanded(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: AppType.cardTitleBold(color: AppColors.textHi),
          ),
        ),
        IconButton(
          onPressed: onNext,
          icon: Icon(
            tlChevronFwd,
            size: 18,
            // المعطَّل باهت: الحدّ الزمنيّ يُرى لا يُكتشف بالمحاولة.
            color: onNext == null ? AppColors.textLow : AppColors.textMid,
          ),
        ),
      ],
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.report, this.focus});
  final TrafficReport report;
  /// «شهريّ»: الشهر المختار وحده — null ⇒ مجموع المدّة كلّها («يوميّ» = الشهر، كالكرت).
  final TrafficBucket? focus;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final f = focus;
    final total = f?.total ?? report.total;
    final rx = f?.rx ?? report.buckets.fold<int>(0, (a, b) => a + b.rx);
    final tx = f?.tx ?? report.buckets.fold<int>(0, (a, b) => a + b.tx);
    return Row(
      children: [
        Expanded(child: _tile(tl('الإجمالي'), total, AppColors.brand)),
        const SizedBox(width: Sp.sm),
        Expanded(child: _tile(tl('التحميل'), rx, AppColors.success)),
        const SizedBox(width: Sp.sm),
        Expanded(child: _tile(tl('الرفع'), tx, AppColors.info)),
      ],
    );
  }

  Widget _tile(String label, int bytes, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.borderSoft),
        ),
        child: Column(
          children: [
            Text(label, style: AppType.micro(color: AppColors.textMid)),
            const SizedBox(height: 3),
            Text(
              fmtBytes(bytes),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.cardTitleBold(color: c),
            ),
          ],
        ),
      );
}

/// «شهر 11» فوق المربّعات — رقمٌ لا اسم (المالك ١٦ و٢٩ نوفمبر: «رقم شهر بالاجنبي») — و«انقر على عمودٍ…» حين يوجد غيره.
class _FocusLabel extends StatelessWidget {
  const _FocusLabel({required this.month, required this.canPick});
  final int month;
  final bool canPick;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: tl('شهر {0}', [month]), style: AppType.bodyStrong(color: AppColors.textHi)),
        if (canPick) TextSpan(text: tl('  ·  انقر على عمود شهرٍ لعرضه'), style: AppType.micro(color: AppColors.textMid)),
      ]),
      key: const ValueKey('cons-focus-label'),
      textAlign: TextAlign.center,
      maxLines: 2,
    );
  }
}

/// أعمدة بسيطة مرسومة بالودجات لا بمكتبة رسم.
///
/// المطلوب هنا مقارنةٌ بصريّة بين خانات لا تحليلٌ بيانيّ: أيّ يومٍ
/// أثقل، وهل الشهر يتصاعد. الأعمدة تكفي، ولا تجرّ مكتبةً إلى شاشة
/// تُفتح من شيت.
class _Bars extends StatefulWidget {
  const _Bars({required this.report, required this.type, this.selected, this.onPick});
  final TrafficReport report;
  final String type;
  /// «شهريّ»: خانة المربّعات (مميَّزة) — null ⇒ كلّها بلونٍ واحد كما كانت.
  final int? selected;
  /// «شهريّ»: النقر على عمودٍ يختار شهره — null ⇒ أعمدةٌ لا تُنقر («يوميّ»).
  final ValueChanged<int>? onPick;

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> {
  /// عرض الخانة: عمود [_Bar] ‏58 + هامشاه 3+3.
  static const double _slot = 64;
  ScrollController? _ctrl;
  TrafficReport? _ctrlFor;
  double? _ctrlWidth;

  /// «شهريّ»: تقريرٌ جديد يُفتح والعمود المختار في الوسط — الشهر ١١ كان خارج الشاشة والظاهر كلّه باهتاً. النقر لا يحرّك القائمة.
  double _offsetFor(double viewport) {
    final s = widget.selected;
    if (s == null) return 0;
    final i = widget.report.buckets.indexWhere((b) => b.index == s);
    if (i < 0) return 0;
    final content = widget.report.buckets.length * _slot + Sp.xs * 2;
    final max = content > viewport ? content - viewport : 0.0;
    return (Sp.xs + i * _slot + _slot / 2 - viewport / 2).clamp(0.0, max);
  }

  /// متحكّمٌ واحد لعمر الأعمدة؛ تقريرٌ جديد (أو عرضٌ جديد) ⇒ قفزةٌ بعد الإطار الأوّل إلى العمود المختار. (initialScrollOffset
  /// لا يكفي: الموضع الجديد يرث بكسلات القديم/المحفوظ.) keepScrollOffset:false — لا يستعيد PageStorage موضع «يوميّ».
  ScrollController _controllerFor(double width) {
    final c = _ctrl ??= ScrollController(keepScrollOffset: false);
    if (!identical(_ctrlFor, widget.report) || _ctrlWidth != width) {
      _ctrlFor = widget.report;
      _ctrlWidth = width;
      final target = _offsetFor(width);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !c.hasClients) return;
        final p = c.position;
        c.jumpTo(target.clamp(p.minScrollExtent, p.maxScrollExtent));
      });
    }
    return c;
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final report = widget.report;
    final selected = widget.selected;
    final onPick = widget.onPick;
    final peak = report.peak;
    if (peak <= 0) return const SizedBox.shrink();
    final unit = _unitFor(peak);
    // اليوميّ 31 عموداً لا تتّسع في عرض الشاشة، فيُمرَّر أفقيّاً.
    final bars = [
      for (final b in report.buckets)
        _Bar(
          bucket: b,
          peak: peak,
          unit: unit,
          // ⚠️ أرقام لا أسماء شهور عربيّة (طلب المستخدم 2026-09-01):
          // «كانون٢» و«تشرين١» لا يعرفهما أغلب المستخدمين، وSAS4 نفسه
          // يكتبها `2026-1` في جدوله. الرقم لا يحتاج ترجمة ولا يُقصّ.
          label: '${b.index}',
          selected: selected == null ? null : selected == b.index,
          onTap: onPick == null ? null : () => onPick(b.index),
        ),
    ];
    // ⚠️ الوضعان يُمرَّران أفقيّاً بعرضٍ ثابت.
    //
    // كان الشهريّ يوزّع 12 عموداً على العرض بـ`Expanded`، فينال كلٌّ
    // نحو 28 نقطة — لا تتّسع لرقمٍ ووحدته. والتوزيع يجعل العمود يضيق
    // كلّما ضاقت الشاشة، فالجهاز الصغير يفقد الأرقام أوّلاً.
    //
    // العرض الثابت يفصل قراءة العمود عن حجم الشاشة: يُرى منه ما يُرى،
    // ويُمرَّر الباقي. (طلب المستخدم 2026-09-01: «وسّع السجلات».)
    return SizedBox(
      height: 158,
      child: LayoutBuilder(
        builder: (context, box) => ListView(
          controller: _controllerFor(box.maxWidth),
          scrollDirection: Axis.horizontal,
          reverse: true, // RTL: الخانة 1 على اليمين
          padding: const EdgeInsets.symmetric(horizontal: Sp.xs),
          children: bars,
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.bucket,
    required this.peak,
    required this.unit,
    required this.label,
    this.selected,
    this.onTap,
  });
  final TrafficBucket bucket;
  final int peak;
  final ({int div, String name}) unit;
  final String label;
  /// null ⇒ لا اختيار (يوميّ)؛ false ⇒ عمودٌ باهت غير مختار؛ true ⇒ شهر المربّعات.
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final ratio = peak > 0 ? bucket.total / peak : 0.0;
    final on = bucket.total > 0;
    final dim = selected == false;
    final column = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: SizedBox(
        // ⚠️ 58 لا 46: الفاصلة أضافت محرفاً («1,200GB» = 8 محارف بدل
        // 7)، والوحدة الملوّنة محرفان. القياس بالخطّ المُجمَّع يعطي
        // نحو 50 نقطة لأطول نصّ، والباقي هامش لتكبير خطّ النظام
        // المسموح حتّى 1.2.
        width: 58,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (on)
              // الرقم بلون النصّ والوحدة بلون البراند بجانبه: الوحدة
              // حاضرة ولا تزاحم الرقم على الانتباه.
              //
              // ⚠️ والمقارنة تبقى سليمة لأنّ الوحدة **واحدة للرسم
              // كلّه** (مشتقّة من أعلى عمود). لو اختلفت بين عمودين
              // لعاد العيب: «500M» و«20G» رقمان لا يُقارَنان بينما
              // العمودان فوقهما يُقارَنان.
              //
              // `micro` بلا copyWith — حارس design_scales يمنع
              // المقاسات خارج السلّم وهو محقّ.
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: _scaled(bucket.total, unit.div),
                    style: AppType.micro(color: AppColors.textHi),
                  ),
                  TextSpan(
                    text: unit.name,
                    style: AppType.micro(color: AppColors.brandAccent),
                  ),
                ]),
                maxLines: 1,
              ),
            const SizedBox(height: 2),
            Expanded(
              child: FractionallySizedBox(
                alignment: Alignment.bottomCenter,
                // حدٌّ أدنى مرئيّ: عمودٌ بارتفاع صفر لا يُميَّز عن غيابٍ
                // تامّ، والفرق بينهما معلومة.
                heightFactor: on ? (ratio < 0.02 ? 0.02 : ratio) : 0.0,
                child: Container(
                  decoration: BoxDecoration(
                    // «شهريّ»: شهر المربّعات بلونه الكامل والبقيّة باهتة — يُرى أيّ عمودٍ تقرأ أرقامه.
                    color: dim ? AppColors.brand.withValues(alpha: 0.38) : AppColors.brand,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: selected == true ? AppType.microBold(color: AppColors.textHi) : AppType.micro(color: AppColors.textLow),
            ),
          ],
        ),
      ),
    );
    final tap = onTap;
    if (tap == null) return column;
    return Semantics(
      button: true,
      selected: selected == true,
      label: tl('شهر {0}', [label]),
      child: InkWell(
        key: ValueKey('cons-bar-${bucket.index}'),
        onTap: tap,
        borderRadius: BorderRadius.circular(R.sm),
        child: column,
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(icon, size: 30, color: AppColors.textLow),
          const SizedBox(height: Sp.sm),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppType.label(color: AppColors.textMid),
          ),
        ],
      ),
    );
  }
}
