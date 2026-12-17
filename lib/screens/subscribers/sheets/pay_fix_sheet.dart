import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/pay_fixes_api.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/util/ar_date.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../services/employee_visibility.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تصحيح الدفع» (١٠ ديسمبر ٢٠٢٦ — المالك: «يفعلون عن خطأ نقدي وبعدين يريد يلغيها المدير ويرجع يضيف عليها دين») — نافذة التأكيد.
///
/// تفعيلٌ سُجّل نقداً والصحيح بالدين — كلّه، أو جزئيّاً بمبلغ المدفوع فعلاً: يصير الفرق ديناً على المشترك، وينقص من الصندوق من
/// حساب من سجّل التفعيل، والتفعيل نفسه يبقى بتاريخه (الساس فعّله فعلاً) والتصحيح يُسجَّل بوقته. ونتيجةٌ لم يؤكّدها الساس تُحسم هنا
/// بعد أن يتحقّق المدير من دين المشترك.
///
/// القواعد كلّها بالخادم (`server/payFixes.js`): هذه تعرض ما يقوله وترسل ما رآه المدير — النقد من المعاينة و[subscriber] (يوزر المشترك
/// في القائمة) — ليطابقه الخادم بسطر التفعيل [activationId] قبل أيّ شيء. [cash]: النقد كما عُرض في القائمة (حتى تصل المعاينة).
///
/// تُرجع `true` حين تغيّر شيء (صُحّح، أو حُسم تصحيحٌ معلّق، أو صار «بانتظار حسم») لتُحدَّث القائمة التي فُتحت منها.
Future<bool?> showPayFixSheet(
  BuildContext context, {
  required int activationId,
  required num cash,
  required String subscriber,
  // «ما يراه الموظّف»: اسمه العربيّ — لموظّفٍ أُخفي عنه اليوزر العنوان به (أو «بلا اسم»)؛ ومن يرى اليوزرات كما كان
  String? name,
  // «كل الشركات» (١٧ ديسمبر): مفتاح شركة صفّ المشترك — المعاينة والتنفيذ والحسم لها صراحةً (null ⇒ المفتوحة)
  String? company,
}) {
  return showAppSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _PayFixSheet(activationId: activationId, cash: cash, subscriber: subscriber, name: name, company: company),
  );
}

String _iqd(num n) => '$kCurrencyCode ${formatIQD(n)}';

String _when(DateTime? d) {
  if (d == null) return '—';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${iqDateOf(l)} · ${two(l.hour)}:${two(l.minute)}';
}

class _PayFixSheet extends StatefulWidget {
  const _PayFixSheet({required this.activationId, required this.cash, required this.subscriber, this.name, this.company});
  final int activationId;
  final num cash;
  final String subscriber;
  final String? name;
  final String? company;

  @override
  State<_PayFixSheet> createState() => _PayFixSheetState();
}

class _PayFixSheetState extends State<_PayFixSheet> {
  PayFixPreview? _p;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  /// null = لم يختر بعد.
  PayFixTo? _to;

  /// تصحيحٌ لم تتأكّد نتيجته في هذه الجلسة (من ردّ التصحيح) — رقم قيده ومبلغه.
  int? _unknownId;
  num? _unknownAmount;

  /// تغيّر شيءٌ في الخادم ولو لم يكتمل (صار «بانتظار حسم») — القائمة تُحدَّث عند الإغلاق.
  bool _dirty = false;

  final _paid = TextEditingController();
  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    _paid.addListener(_onPaid);
    _load();
  }

  @override
  void dispose() {
    _paid.removeListener(_onPaid);
    _paid.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _onPaid() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await PayFixesApi.preview(widget.activationId, company: widget.company);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _p = r.data;
      _error = r.data == null ? (r.message ?? tl('تعذّرت قراءة التفعيل')) : null;
    });
  }

  /// قيدٌ بانتظار حسم: من ردّ التصحيح الآن، أو قائمٌ من قبل (المعاينة).
  int? get _resolveId {
    if (_unknownId != null) return _unknownId;
    final v = _p?.existing;
    return v != null && v.isUnknown ? v.fixId : null;
  }

  /// النقد المسجَّل: من المعاينة (سطر التفعيل نفسه) — وحتى تصل، كما عُرض في القائمة.
  num get _cash => _p?.cash ?? widget.cash;

  String get _who {
    final p = _p;
    if (p == null || p.recorderEmployeeId == null) return tl('المدير');
    return p.recorderUsername ?? tl('الموظّف');
  }

  /// المدفوع فعلاً كما سيُحفظ: اختصار الآلاف (٢٥ ⇒ ٢٥٬٠٠٠) يُطبَّق هنا كما يطبّقه الحقل عند الخروج منه — فالتأكيد والفرق المعروض لا
  /// ينتظران خروج المؤشّر.
  int? get _paidValue {
    final raw = AmountShorthand.parse(_paid.text);
    return raw <= 0 ? null : AmountShorthand.expand(raw);
  }

  bool get _paidOk {
    if (_to == PayFixTo.debt) return true;
    final v = _paidValue;
    return _to == PayFixTo.partial && v != null && v > 0 && v < _cash;
  }

  /// ما يصير ديناً — null قبل اختيارٍ صالح.
  num? get _diff {
    if (_to == null || !_paidOk) return null;
    return _cash - (_to == PayFixTo.partial ? (_paidValue ?? 0) : 0);
  }

  bool get _showForm => !_loading && _error == null && _resolveId == null && (_p?.canFix ?? false);

  void _close() => Navigator.of(context).pop(_dirty ? true : null);

  Future<void> _confirm() async {
    final p = _p;
    final to = _to;
    final diff = _diff;
    if (p == null || !p.canFix || to == null || diff == null || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final r = await PayFixesApi.run(
      activationId: widget.activationId,
      to: to,
      paid: to == PayFixTo.partial ? _paidValue : null,
      expectCash: p.cash!,
      expectSubscriber: widget.subscriber,
      reason: _reason.text,
      company: widget.company,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      // صار الفرق ديناً على المشترك ⇒ قوائمه وصفحته تُحدَّث
      SubscriberEvents.notifyChange();
      showSheetSnack(
        context,
        r.duplicate ? tl('هذا التفعيل صُحّح سابقاً') : tl('صُحّح الدفع — صار {0} ديناً على المشترك ونقص من الصندوق', [_iqd(diff)]),
      );
      Navigator.of(context).pop(true);
      return;
    }
    if (r.code == 'OUTCOME_UNKNOWN' && r.fixId != null) {
      // لا «فشل» ولا «نجح»: الساس لم يؤكّد — يُحسم بعد أن يتحقّق المدير
      setState(() {
        _unknownId = r.fixId;
        _unknownAmount = diff;
        _dirty = true;
      });
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر تصحيح الدفع'), isError: true);
    // ما تغيّر تحتنا (سطرٌ لا يطابق، عمليّةٌ جارية) أو طلبٌ لا نعرف مصيره ⇒ الحال من الخادم قبل أيّ إعادة
    if (r.code == 'ACTIVATION_MISMATCH' || r.code == 'IN_PROGRESS' || r.code == 'NETWORK') {
      _dirty = true;
      await _load();
    }
  }

  Future<void> _resolve(bool applied) async {
    final id = _resolveId;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    final r = await PayFixesApi.resolve(id, applied: applied, company: widget.company);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الحسم'), isError: true);
      return;
    }
    // «ما انضاف» وحركة الدين مكتوبةٌ في الدفتر: الخادم يُكمل التصحيح ويقول «صُحّح» — لا نقول «التفعيل كما كان».
    final fixed = applied || r.corrected;
    if (fixed) SubscriberEvents.notifyChange();
    showSheetSnack(
      context,
      r.corrected
          ? tl('الدين كان قد أُضيف فعلاً — سُجّل التصحيح ونقص المبلغ من الصندوق')
          : applied
              ? tl('سُجّل التصحيح — نقص المبلغ من الصندوق')
              : tl('أُسقط التصحيح — التفعيل كما كان'),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final who = Sees.usernames ? widget.subscriber : Sees.nameOf(widget.name, widget.subscriber);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.pencilLine300,
        title: tl('تصحيح الدفع'),
        subtitle: isoJoin([who, tl('سُجّل {0} نقداً', [_iqd(_cash)])], ' — '),
        tint: AppColors.warning,
        tintBg: AppColors.warningSoftBg,
        onClose: _close,
      ),
      footer: _showForm
          ? SheetFooterBar(
              label: _busy ? tl('جارٍ التصحيح...') : tl('تأكيد التصحيح'),
              icon: LucideIcons.pencilLine300,
              color: AppColors.warningFill,
              enabled: _diff != null,
              busy: _busy,
              onPressed: _confirm,
              leading: SheetSecondaryButton(label: tl('تراجع'), onTap: _busy ? () {} : _close),
            )
          : null,
      body: _body(),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Sp.huge),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final p = _p;
    if (p == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _note(_error ?? tl('تعذّرت قراءة التفعيل'), AppTone.danger, LucideIcons.circleAlert300),
          const SizedBox(height: Sp.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(LucideIcons.refreshCw300, size: 14),
              label: Text(tl('إعادة المحاولة')),
            ),
          ),
        ],
      );
    }
    if (_resolveId != null) return _resolveBody(p);
    if (!p.canFix) {
      return _note(p.blockedMessage ?? tl('هذا التفعيل لا يُصحَّح من هنا'), AppTone.neutral, LucideIcons.info300);
    }
    final diff = _diff;
    final paidTyped = _paid.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetRowsGroup(rows: [
          if (p.price != null) SheetRowData(label: tl('سعر التفعيل'), value: _iqd(p.price!)),
          SheetRowData(label: p.isPartial ? tl('المسجَّل نقداً (جزئي)') : tl('المسجَّل نقداً'), value: _iqd(_cash), strong: true),
          SheetRowData(label: tl('سجّله'), value: _who),
          // قيم الصفوف تُرسم LTR (للأرقام واليوزرات): التاريخ يُعزل RTL كبقيّة الصفوف («21:45 · 2026/11/01»: التاريخ يميناً)
          SheetRowData(label: tl('التاريخ'), value: iso(_when(p.at))),
        ]),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('ما الدفع الصحيح لهذا التفعيل؟'),
          gap: 9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ChoiceCard(
                key: const ValueKey('payfix-to-debt'),
                selected: _to == PayFixTo.debt,
                enabled: !_busy,
                icon: LucideIcons.handCoins300,
                title: tl('كلّه دين'),
                text: tl('لم نستلم شيئاً — يصبح {0} ديناً على المشترك.', [_iqd(_cash)]),
                onTap: () => setState(() => _to = PayFixTo.debt),
              ),
              const SizedBox(height: Sp.sm),
              _ChoiceCard(
                key: const ValueKey('payfix-to-partial'),
                selected: _to == PayFixTo.partial,
                enabled: !_busy,
                icon: LucideIcons.circleDollarSign300,
                title: tl('جزئي'),
                text: tl('استلمنا جزءاً — اكتب المدفوع فعلاً، والباقي يصبح ديناً.'),
                onTap: () => setState(() => _to = PayFixTo.partial),
              ),
              if (_to == PayFixTo.partial) ...[
                const SizedBox(height: Sp.sm),
                SheetBox(
                  focused: paidTyped,
                  radius: 18,
                  padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 12),
                  child: AmountTextField(
                    key: const ValueKey('payfix-paid'),
                    controller: _paid,
                    enabled: !_busy,
                    autofocus: true,
                    hint: tl('المدفوع فعلاً'),
                    onValue: (_) => setState(() {}),
                  ),
                ),
                if (paidTyped && !_paidOk) ...[
                  const SizedBox(height: Sp.x6),
                  Text(
                    tl('المدفوع فعلاً يجب أن يكون أكبر من صفر وأقلّ من {0}', [_iqd(_cash)]),
                    style: AppType.micro(color: AppTone.danger.onSoft).copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (diff != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            key: const ValueKey('payfix-effects'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: AppColors.surfaceSunken,
              borderRadius: BorderRadius.circular(R.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tl('يصبح {0} ديناً على المشترك.', [_iqd(diff)]), style: _explain),
                const SizedBox(height: Sp.x6),
                Text(tl('ينقص {0} من الصندوق — من حساب {1}.', [_iqd(diff), iso(_who)]), style: _explain),
                const SizedBox(height: Sp.x6),
                Text(tl('التفعيل يبقى بتاريخه، والتصحيح يُسجَّل باسمك الآن.'), style: _explain),
              ],
            ),
          ),
        ],
        if (p.settlementNumber != null) ...[
          const SizedBox(height: Sp.sm),
          Text(
            tl('هذا التفعيل ضمن تسوية #{0} — التصحيح يُحسب في الحساب الحاليّ، والتسوية تبقى كما هي.', [p.settlementNumber]),
            style: AppType.muted().copyWith(height: 1.55),
          ),
        ],
        const SizedBox(height: Sp.lg),
        SheetNoteField(
          controller: _reason,
          hint: tl('السبب (اختياريّ)'),
          maxLength: 200,
          enabled: !_busy,
        ),
      ],
    );
  }

  TextStyle get _explain => AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.55, fontWeight: FontWeight.w500);

  /// تصحيحٌ لم يؤكّد الساس نتيجته: المدير يتحقّق من دين المشترك ثمّ يحسم — لا إعادة قبل الحسم.
  Widget _resolveBody(PayFixPreview p) {
    final amount = _unknownAmount ?? p.existing?.amount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _note(
          amount != null && amount > 0
              ? tl('الساس لم يؤكّد إضافة الدين. افتح المشترك وانظر إلى دينه: إذا زاد {0} فقد أُضيف، وإن بقي كما هو فلم يُضَف.', [_iqd(amount)])
              : tl('الساس لم يؤكّد إضافة الدين. افتح المشترك وانظر إلى دينه: إذا زاد بمبلغ التصحيح فقد أُضيف، وإن بقي كما هو فلم يُضَف.'),
          AppTone.warning,
          LucideIcons.triangleAlert300,
        ),
        const SizedBox(height: Sp.lg),
        _WideButton(
          label: tl('أُضيف الدين — سجّل التصحيح'),
          filled: true,
          busy: _busy,
          onTap: () => _resolve(true),
        ),
        const SizedBox(height: Sp.sm),
        _WideButton(
          label: tl('لم يُضَف — التفعيل كما كان'),
          filled: false,
          busy: _busy,
          onTap: () => _resolve(false),
        ),
      ],
    );
  }

  Widget _note(String text, AppTone tone, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tone.softBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: tone.softBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 16, color: tone.onSoft),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              text,
              style: AppType.rowValue(color: tone.onSoft).copyWith(height: 1.6, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// بطاقة اختيارٍ (راديو): المختارة بحدّ البراند وخلفيّته الخفيفة — كنافذة «إلغاء تسديد».
class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    super.key,
    required this.selected,
    required this.enabled,
    required this.icon,
    required this.title,
    required this.text,
    required this.onTap,
  });
  final bool selected;
  final bool enabled;
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: Material(
        color: selected ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(R.lg),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(
                color: selected ? AppColors.brand : AppColors.controlBorder,
                width: selected ? BW.selected : BW.normal,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: selected ? AppColors.brand : AppColors.surfaceSunken,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 14, color: selected ? AppColors.onBrand : AppColors.textMid),
                ),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppType.rowValue(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: Sp.xxs),
                      Text(text, style: AppType.body(color: AppColors.textMid).copyWith(height: 1.55)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// زرّ عريض بارتفاع أزرار الشيت — المملوء للحسم «انضاف الدين»، والمحدَّد لـ«ما انضاف».
class _WideButton extends StatelessWidget {
  const _WideButton({required this.label, required this.filled, required this.busy, required this.onTap});
  final String label;
  final bool filled;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = busy
        ? AppColors.textHint
        : filled
            ? AppColors.onBrand
            : AppColors.textBody;
    return SizedBox(
      height: H.button,
      child: Material(
        color: busy
            ? AppColors.surfaceDisabled
            : filled
                ? AppColors.warningFill
                : AppColors.surface,
        borderRadius: BorderRadius.circular(R.button),
        child: InkWell(
          onTap: busy ? null : onTap,
          borderRadius: BorderRadius.circular(R.button),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.button),
              border: filled || busy ? null : Border.all(color: AppColors.borderSoft),
            ),
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
            child: Center(
              child: Text(
                label,
                style: AppType.button(color: fg),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
