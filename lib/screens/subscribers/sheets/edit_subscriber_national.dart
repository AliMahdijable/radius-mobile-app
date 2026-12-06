part of 'edit_subscriber_sheet.dart';

// ═══════════ المشروع الوطنيّ: «تعديل» = تغيير الباقة وحدها (٦ ديسمبر — قرار المالك «٢») ═══════════
//
// البوّابة لا تعدّل بيانات المشترك من هنا (قدرة subscribers.edit false)، فنافذة «تعديل» للوطنيّ حقل الباقة وقسمه وحدهما:
//   • «حالاً» ⇒ «تفعيل بهذه الباقة»: تُغلق النافذة ويُفتح «تفعيل» عليها (التنبيه القاطع هناك، والدفع كأيّ تفعيل).
//   • «عند انتهاء الاشتراك» (مفتاح watani_plansched، للفعّال) ⇒ معاينة الخادم ثمّ «جدولة التغيير»: لا يُخصم شيءٌ الآن، والبيع/الدين
//     والكلفة يوم يبدأ؛ ويُلغى قبل موعده من «إلغاء الجدولة».
// كالموقع (`components/subscribers/WataniPlanChange.tsx`) في النصوص والقرارات. كان الحقل يُقفل بـ«صلاحيّتك في الساس لا تسمح بتغيير
// باقة المشترك» (can_change_profile:false من activation-data) فظنّ الوكيل أنّ باقة الوطنيّ لا تتغيّر.

/// سطرٌ تحت «مجدول»: ما يُسجَّل يوم يبدأ — من عندنا (بنوع الدفع) أو من البوّابة مباشرةً (لا مال عندنا).
String nationalPendingNote(NationalPendingPlan p) {
  final lead = p.unconfirmed ? tl('لم تؤكّده البوّابة بعد — ') : '';
  final String body;
  if (!p.ours) {
    body = tl('جُدول من البوّابة مباشرةً — لا يُسجَّل عندنا بيعٌ ولا دينٌ يوم يبدأ.');
  } else {
    final what = switch (p.payType) {
      NationalPayType.cash => tl('بيعٌ نقديّ'),
      NationalPayType.partial => tl('بيعٌ بدفعٍ جزئيّ'),
      _ => tl('دين'),
    };
    final price = p.price;
    final amount = price != null && price > 0 ? tl(' بـ{0}', [withCurrency(formatIQD(price))]) : '';
    body = tl('يوم يبدأ يُسجَّل {0}{1} وتُخصم الكلفة من محفظتك.', [what, amount]);
  }
  return '$lead$body';
}

class _NationalPlanSection extends StatefulWidget {
  const _NationalPlanSection({
    super.key,
    required this.sub,
    required this.paid,
    required this.pickedId,
    required this.pickedName,
    required this.onActivateWith,
    required this.onScheduled,
    required this.onStale,
  });

  final Subscriber sub;
  final NationalPlanChange paid;
  final int pickedId;
  final String pickedName;

  /// «حالاً»: تُغلق «تعديل» ويُفتح «تفعيل» على الباقة المختارة.
  final ValueChanged<int> onActivateWith;

  /// جُدول (الخادم قال «scheduled») — المجدول الجديد لسطره.
  final ValueChanged<NationalPendingPlan> onScheduled;

  /// الحال تغيّر أو لم يتأكّد — يُقرأ من جديد (لا إعادة إرسال).
  final VoidCallback onStale;

  @override
  State<_NationalPlanSection> createState() => _NationalPlanSectionState();
}

class _NationalPlanSectionState extends State<_NationalPlanSection> {
  late PackageChangeTiming _timing =
      widget.paid.offersSchedule ? PackageChangeTiming.schedule : PackageChangeTiming.immediate;
  NationalPlanQuote? _quote;
  String? _quoteErr;
  bool _quoteLoading = false;
  NationalPayType? _pay;
  final TextEditingController _partialCtrl = TextEditingController();
  int _partial = 0;
  bool _busy = false;

  NationalPayType get _payType => _pay ?? _quote?.defaultPayType ?? NationalPayType.debt;

  @override
  void initState() {
    super.initState();
    if (_timing == PackageChangeTiming.schedule) unawaited(_fetchQuote());
  }

  @override
  void dispose() {
    _partialCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchQuote() async {
    final idx = widget.sub.idx;
    if (idx == null || _quoteLoading) return;
    setState(() {
      _quoteLoading = true;
      _quoteErr = null;
    });
    final r = await MergedOps.run(
        widget.sub, () => SubscribersApi.fetchPlanScheduleQuote(idx, widget.pickedId.toString()));
    if (!mounted) return;
    setState(() {
      _quoteLoading = false;
      final q = NationalPlanQuote.tryParse(r.data);
      _quote = q;
      _quoteErr = q == null ? (r.message ?? tl('تعذّر قراءة السعر وموعد البدء الآن')) : null;
    });
  }

  /// «جزئي»: المبلغ بين 1 والسعر — وإلّا السبب تحت الحقل والزرّ معطّل.
  String? get _partialError {
    if (_payType != NationalPayType.partial) return null;
    final price = _quote?.price.round() ?? 0;
    if (_partial < 1 || _partial > price) return tl('اكتب مبلغاً بين 1 و{0}', [formatIQD(price)]);
    return null;
  }

  bool get _canSchedule => !_busy && _quote != null && _partialError == null;

  Future<void> _schedule() async {
    final idx = widget.sub.idx;
    final q = _quote;
    if (idx == null || q == null || !_canSchedule) return;
    final pay = _payType;
    setState(() => _busy = true);
    final r = await MergedOps.write(
      widget.sub,
      () => SubscribersApi.schedulePlanChange(
        idx: idx,
        profileId: widget.pickedId.toString(),
        paymentType: pay.wire,
        partialAmount: pay == NationalPayType.partial ? _partial : null,
      ),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final d = r.data ?? const <String, dynamic>{};
      final pid = d['profile_id'];
      final price = d['price'];
      SubscriberEvents.notifyChange();
      unawaited(showSheetSnack(context, tl('جُدول تغيير الباقة — لا شيء يُخصم الآن، ويُسجَّل يوم يبدأ')));
      widget.onScheduled(NationalPendingPlan(
        profileId: pid is int ? pid : int.tryParse('${pid ?? ''}') ?? widget.pickedId,
        profileName: (d['profile_name']?.toString().trim().isNotEmpty ?? false)
            ? d['profile_name'].toString().trim()
            : widget.pickedName,
        startsAt: d['starts_at']?.toString() ?? q.startsAt,
        ours: true,
        payType: NationalPayType.fromWire(d['payment_type']) ?? pay,
        price: price is num ? price : q.price,
      ));
      return;
    }
    final code = r.code ?? '';
    if (code == 'OUTCOME_UNKNOWN') {
      // لم يتأكّد — لا «فشل» ولا إعادة: يُقرأ الحال من جديد ليعرض ما عند البوّابة فعلاً.
      unawaited(showSheetSnack(context, r.message ?? tl('لم يتأكّد إن جُدول التغيير — افتح «تعديل» المشترك بعد دقيقة قبل أيّ إعادة')));
      widget.onStale();
      return;
    }
    unawaited(showSheetSnack(context, r.message ?? tl('تعذّر جدولة تغيير الباقة'), isError: true));
    if (code == 'PLAN_SCHEDULE_OPEN' || code == 'IN_PROGRESS') widget.onStale();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final paid = widget.paid;
    final instant = _timing == PackageChangeTiming.immediate;
    return Column(
      key: const ValueKey('national-plan'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (paid.offersSchedule) ...[
          const SizedBox(height: Sp.md),
          _FieldLabel(label: tl('المشترك فعّال — متى تتغيّر الباقة؟')),
          _TimingChoice(
            value: _timing,
            enabled: !_busy,
            onSelect: (t) {
              setState(() => _timing = t);
              if (t == PackageChangeTiming.schedule && _quote == null && !_quoteLoading) unawaited(_fetchQuote());
            },
          ),
        ],
        const SizedBox(height: Sp.sm),
        if (instant) ..._instantParts(paid) else ..._scheduleParts(),
      ],
    );
  }

  List<Widget> _instantParts(NationalPlanChange paid) {
    final active = paid.active == true;
    return [
      _PackageNote(
        icon: active ? LucideIcons.triangleAlert300 : LucideIcons.info300,
        tone: active ? AppTone.warning : AppTone.neutral,
        text: paid.instantNote ??
            (active
                ? tl('«حالاً»: تبدأ الباقة الجديدة الآن لشهرٍ كامل وتضيع أيّامه الباقية بلا استرداد — والدفع كأيّ تفعيل')
                : tl('«حالاً»: المشترك منتهٍ — تبدأ الباقة الجديدة الآن لشهرٍ كامل كأيّ تفعيل')),
      ),
      const SizedBox(height: Sp.sm),
      FilledButton.icon(
        key: const ValueKey('national-activate-with'),
        onPressed: () => widget.onActivateWith(widget.pickedId),
        icon: const Icon(LucideIcons.zap300, size: 18),
        label: Text(tl('تفعيل بهذه الباقة')),
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.brandAccent,
          foregroundColor: AppColors.onBrand,
          minimumSize: const Size.fromHeight(44),
        ),
      ),
      const SizedBox(height: Sp.xs),
      Text(
        tl('تُفتح نافذة «تفعيل» على هذه الباقة، والدفع فيها.'),
        style: AppType.muted(color: AppColors.textMid),
      ),
    ];
  }

  List<Widget> _scheduleParts() {
    final q = _quote;
    if (_quoteLoading && q == null) {
      return [
        _PackageNote(
          icon: LucideIcons.loaderCircle300,
          tone: AppTone.neutral,
          busy: true,
          text: tl('لحظةً — يُقرأ السعر وموعد البدء من البوّابة…'),
        ),
      ];
    }
    if (q == null) {
      return [
        _PackageStateRetry(
          text: _quoteErr ?? tl('تعذّر قراءة السعر وموعد البدء الآن'),
          enabled: !_quoteLoading,
          onRetry: () => unawaited(_fetchQuote()),
        ),
      ];
    }
    final prices = Sees.prices;
    final pay = _payType;
    return [
      _QuoteRows(rows: [
        (label: tl('تبدأ'), value: q.startsAt, ltr: true, strong: false),
        (label: tl('وتنتهي'), value: q.newExpiration, ltr: true, strong: false),
        if (prices) (label: tl('سعر الباقة للمشترك'), value: withCurrency(formatIQD(q.price)), ltr: true, strong: true),
        if (prices && q.discount > 0) (label: tl('منه خصم'), value: withCurrency(formatIQD(q.discount)), ltr: true, strong: false),
        if (prices && q.cost != null)
          (label: tl('كلفتها من محفظتك يوم تبدأ'), value: withCurrency(formatIQD(q.cost!)), ltr: true, strong: false),
      ]),
      if (q.balanceLow) ...[
        const SizedBox(height: Sp.sm),
        _PackageNote(
          icon: LucideIcons.triangleAlert300,
          tone: AppTone.warning,
          text: tl('رصيد محفظتك الآن أقلّ من الكلفة — اشحنه قبل موعد البدء وإلّا لا يتفعّل التغيير.'),
        ),
      ],
      const SizedBox(height: Sp.md),
      _FieldLabel(label: tl('يُسجَّل يوم يبدأ')),
      _PayChoice(
        value: pay,
        enabled: !_busy,
        onSelect: (t) => setState(() => _pay = t),
      ),
      if (pay == NationalPayType.partial) ...[
        const SizedBox(height: Sp.sm),
        AmountTextField(
          key: const ValueKey('national-partial'),
          controller: _partialCtrl,
          enabled: !_busy,
          hint: tl('المدفوع الآن من المشترك يوم يبدأ'),
          onValue: (v) => setState(() => _partial = v),
        ),
        if (_partialError != null) ...[
          const SizedBox(height: Sp.xs),
          Text(_partialError!, style: AppType.muted(color: AppTone.warning.onSoft)),
        ],
      ],
      const SizedBox(height: Sp.sm),
      Text(
        tl('لا يُخصم شيءٌ الآن ولا يُسجَّل دين — تُخصم الكلفة من محفظتك ويُسجَّل البيع يوم تبدأ، ويُلغى قبل موعده من «إلغاء الجدولة».'),
        style: AppType.muted(color: AppColors.textMid),
      ),
      const SizedBox(height: Sp.sm),
      FilledButton.icon(
        key: const ValueKey('national-schedule'),
        onPressed: _canSchedule ? _schedule : null,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand),
              )
            : const Icon(LucideIcons.calendarClock300, size: 18),
        label: Text(tl('جدولة التغيير')),
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.brandAccent,
          foregroundColor: AppColors.onBrand,
          minimumSize: const Size.fromHeight(44),
        ),
      ),
    ];
  }
}

/// صفوف المعاينة: التسمية يميناً والقيمة يساراً — القيم اللاتينيّة (التاريخ والمبلغ) بنصٍّ LTR لا تنكسر ولا تُقصّ؛ عرضٌ ضيّق أو خطٌّ
/// مكبَّر ⇒ القيمة تنزل تحت تسميتها كاملةً.
class _QuoteRows extends StatelessWidget {
  const _QuoteRows({required this.rows});
  final List<({String label, String value, bool ltr, bool strong})> rows;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('national-quote'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Sp.sm,
                runSpacing: 2,
                children: [
                  Text(r.label, style: AppType.body(color: AppColors.textMid)),
                  Text(
                    r.value,
                    textDirection: r.ltr ? ui.TextDirection.ltr : null,
                    style: r.strong ? AppType.bodyStrong(color: AppColors.textHi) : AppType.body(color: AppColors.textHi),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// «يُسجَّل يوم يبدأ»: دين · نقدي · جزئي — كخيار «متى؟» شكلاً، والافتراضيّ ما يقوله الخادم (دين).
class _PayChoice extends StatelessWidget {
  const _PayChoice({required this.value, required this.enabled, required this.onSelect});

  final NationalPayType value;
  final bool enabled;
  final ValueChanged<NationalPayType> onSelect;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    Widget option(NationalPayType t, String label) {
      final on = t == value;
      final fg = on ? AppColors.brand : AppColors.textBody;
      return Expanded(
        child: Semantics(
          key: ValueKey('national-pay-${t.wire}'),
          button: true,
          selected: on,
          inMutuallyExclusiveGroup: true,
          child: Material(
            color: on ? AppColors.brandSoftBg : AppColors.surface,
            borderRadius: BorderRadius.circular(R.sm),
            child: InkWell(
              onTap: enabled ? () => onSelect(t) : null,
              borderRadius: BorderRadius.circular(R.sm),
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(R.sm),
                  border: Border.all(
                    color: on ? AppColors.brand : AppColors.controlBorder,
                    width: on ? BW.selected : BW.normal,
                  ),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.x6),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: on ? AppType.bodyStrong(color: fg) : AppType.body(color: fg),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          option(NationalPayType.debt, tl('دين')),
          const SizedBox(width: Sp.sm),
          option(NationalPayType.cash, tl('نقدي')),
          const SizedBox(width: Sp.sm),
          option(NationalPayType.partial, tl('جزئي')),
        ],
      ),
    );
  }
}
