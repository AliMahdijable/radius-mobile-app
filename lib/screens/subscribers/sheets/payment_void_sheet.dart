import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/payment_voids_api.dart';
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

/// «إلغاء تسديد» (١١ نوفمبر ٢٠٢٦ — المالك: «مهمّة لأنّ هسه سبّبت لي مشاكل») — نافذة التأكيد.
///
/// تسديدٌ سُجّل خطأً يُلغى: يرجع دين المشترك وينقص المبلغ من الصندوق، من حساب من استلمه. ولصاحب الصفحة خيارٌ ثانٍ حين وُجدت
/// «إضافة دين» يدويّة بالمبلغ نفسه بعد التسديد: هي الإرجاع — فلا يتغيّر دين المشترك ويُصحَّح الصندوق وحده. ونتيجةٌ لم يؤكّدها
/// الساس تُحسم هنا بعد أن يتحقّق المدير من دين المشترك.
///
/// القواعد كلّها بالخادم (`server/paymentVoids.js`): هذه تعرض ما يقوله وترسل ما رآه المدير في قائمته — [amount] و[subscriber]
/// (يوزر المشترك) — ليطابقه الخادم بسطر التسديد [paymentId] قبل أيّ شيء. لا مبلغ يُكتب هنا.
///
/// تُرجع `true` حين تغيّر شيء (أُلغي التسديد، أو حُسم إلغاءٌ معلّق، أو صار «بانتظار حسم») لتُحدَّث القائمة التي فُتحت منها.
Future<bool?> showPaymentVoidSheet(
  BuildContext context, {
  required int paymentId,
  required num amount,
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
    builder: (_) => _PaymentVoidSheet(paymentId: paymentId, amount: amount, subscriber: subscriber, name: name, company: company),
  );
}

String _iqd(num n) => '$kCurrencyCode ${formatIQD(n)}';

String _when(DateTime? d) {
  if (d == null) return '—';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${iqDateOf(l)} · ${two(l.hour)}:${two(l.minute)}';
}

class _PaymentVoidSheet extends StatefulWidget {
  const _PaymentVoidSheet({required this.paymentId, required this.amount, required this.subscriber, this.name, this.company});
  final int paymentId;
  final num amount;
  final String subscriber;
  final String? name;
  final String? company;

  @override
  State<_PaymentVoidSheet> createState() => _PaymentVoidSheetState();
}

class _PaymentVoidSheetState extends State<_PaymentVoidSheet> {
  /// اختيار «إرجاع الدين الآن» — أرقام إضافات الدين (للربط) كلّها موجبة.
  static const _restore = 0;

  PaymentVoidPreview? _p;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  /// null = لم يختر بعد · [_restore] · أو رقم إضافة الدين المختارة للربط.
  int? _choice;

  /// إلغاءٌ لم تتأكّد نتيجته في هذه الجلسة (من ردّ الإلغاء) — رقم قيده.
  int? _unknownId;

  /// تغيّر شيءٌ في الخادم ولو لم يكتمل (صار «بانتظار حسم») — القائمة تُحدَّث عند الإغلاق.
  bool _dirty = false;

  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await PaymentVoidsApi.preview(widget.paymentId, company: widget.company);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _p = r.data;
      _error = r.data == null ? (r.message ?? tl('تعذّرت قراءة التسديد')) : null;
      // معاينةٌ جديدة: اختيارٌ على مرشّحٍ لم يعد معروضاً لا يبقى
      final c = _choice;
      if (c != null && c != _restore && !(r.data?.candidates.any((x) => x.id == c) ?? false)) _choice = null;
    });
  }

  /// قيدٌ بانتظار حسم: من ردّ الإلغاء الآن، أو قائمٌ من قبل (المعاينة).
  int? get _resolveId {
    if (_unknownId != null) return _unknownId;
    final v = _p?.existing;
    return v != null && v.isUnknown ? v.voidId : null;
  }

  bool get _canLink {
    final p = _p;
    return p != null && p.canLink && p.candidates.isNotEmpty;
  }

  /// بلا مرشّحٍ للربط لا اختيار: الإلغاء إرجاع الدين.
  int? get _effective => _canLink ? _choice : _restore;

  num get _amount => _p?.amount ?? widget.amount;

  String get _who {
    final p = _p;
    if (p == null || p.collectorEmployeeId == null) return tl('المدير');
    return p.collectorUsername ?? tl('الموظّف');
  }

  bool get _showForm => !_loading && _error == null && _resolveId == null && (_p?.canVoid ?? false);

  void _close() => Navigator.of(context).pop(_dirty ? true : null);

  Future<void> _confirm() async {
    final choice = _effective;
    if (_p == null || choice == null || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final r = await PaymentVoidsApi.run(
      paymentId: widget.paymentId,
      expectAmount: widget.amount,
      expectSubscriber: widget.subscriber,
      linkAddId: choice == _restore ? null : choice,
      reason: _reason.text,
      company: widget.company,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      // رجع الدين على المشترك ⇒ قوائمه وصفحته تُحدَّث
      SubscriberEvents.notifyChange();
      showSheetSnack(
        context,
        r.duplicate
            ? tl('هذا التسديد ملغى سابقاً')
            : choice == _restore
                ? tl('أُلغي التسديد — رجع الدين {0} ونقص من الصندوق', [_iqd(_amount)])
                : tl('أُلغي التسديد — نقص {0} من الصندوق (دين المشترك كما هو)', [_iqd(_amount)]),
      );
      Navigator.of(context).pop(true);
      return;
    }
    if (r.code == 'OUTCOME_UNKNOWN' && r.voidId != null) {
      // لا «فشل» ولا «نجح»: الساس لم يؤكّد — يُحسم بعد أن يتحقّق المدير
      setState(() {
        _unknownId = r.voidId;
        _dirty = true;
      });
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر إلغاء التسديد'), isError: true);
    // ما تغيّر تحتنا (سطرٌ لا يطابق، عمليّةٌ جارية) أو طلبٌ لا نعرف مصيره ⇒ الحال من الخادم قبل أيّ إعادة
    if (r.code == 'PAYMENT_MISMATCH' || r.code == 'IN_PROGRESS' || r.code == 'NETWORK') {
      _dirty = true;
      await _load();
    }
  }

  Future<void> _resolve(bool applied) async {
    final id = _resolveId;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    final r = await PaymentVoidsApi.resolve(id, applied: applied, company: widget.company);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الحسم'), isError: true);
      return;
    }
    // «ما رجع» وحركة الإرجاع مكتوبةٌ في الدفتر: الخادم يُكمل الإلغاء ويقول «صُحّح» — لا نقول «التسديد كما كان».
    final voided = applied || r.corrected;
    if (voided) SubscriberEvents.notifyChange();
    showSheetSnack(
      context,
      r.corrected
          ? tl('الدين كان قد رجع فعلاً — سُجّل الإلغاء ونقص المبلغ من الصندوق')
          : applied
              ? tl('سُجّل الإلغاء — نقص المبلغ من الصندوق')
              : tl('أُسقط الإلغاء — التسديد كما كان'),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.undo2300,
        title: tl('إلغاء تسديد'),
        subtitle: isoJoin([Sees.usernames ? widget.subscriber : Sees.nameOf(widget.name, widget.subscriber), _iqd(widget.amount)], ' — '),
        tint: AppColors.error,
        tintBg: AppColors.dangerSoftBg,
        onClose: _close,
      ),
      footer: _showForm
          ? SheetFooterBar(
              label: _busy ? tl('جارٍ الإلغاء...') : tl('تأكيد الإلغاء'),
              icon: LucideIcons.undo2300,
              color: AppColors.errorFill,
              enabled: _effective != null,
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
          _note(_error ?? tl('تعذّرت قراءة التسديد'), AppTone.danger, LucideIcons.circleAlert300),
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
    if (_resolveId != null) return _resolveBody();
    if (!p.canVoid) {
      return _note(p.blockedMessage ?? tl('هذا التسديد لا يُلغى من هنا'), AppTone.neutral, LucideIcons.info300);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetRowsGroup(rows: [
          SheetRowData(label: tl('المبلغ'), value: _iqd(_amount), strong: true),
          SheetRowData(label: tl('استلمه'), value: _who),
          // قيم الصفوف تُرسم LTR (للأرقام واليوزرات): التاريخ يُعزل RTL كبقيّة الصفوف («21:45 · 2026/11/01»: التاريخ يميناً)
          SheetRowData(label: tl('التاريخ'), value: iso(_when(p.at))),
        ]),
        const SizedBox(height: Sp.lg),
        if (_canLink)
          SheetSection(
            label: tl('ماذا صار بدين المشترك بعد هذا التسديد؟'),
            gap: 9,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ChoiceCard(
                  selected: _choice == _restore,
                  enabled: !_busy,
                  icon: LucideIcons.undo2300,
                  title: tl('لم يعُد الدين بعد'),
                  text: tl('يرجع الدين {0} على المشترك الآن، وينقص من الصندوق.', [_iqd(_amount)]),
                  onTap: () => setState(() => _choice = _restore),
                ),
                for (final c in p.candidates) ...[
                  const SizedBox(height: Sp.sm),
                  _ChoiceCard(
                    selected: _choice == c.id,
                    enabled: !_busy,
                    icon: LucideIcons.link2300,
                    title: tl('رجّعناه يدويّاً بإضافة دين'),
                    text: tl('{0}. دين المشترك يبقى كما هو، وينقص المبلغ من الصندوق.', [isoJoin([
                          tl('إضافة دين {0} بتاريخ {1}', [_iqd(c.amount), _when(c.at)]),
                          if ((c.by ?? '').isNotEmpty) c.by!,
                          if ((c.comment ?? '').isNotEmpty) c.comment!,
                        ], ' — ')]),
                    onTap: () => setState(() => _choice = c.id),
                  ),
                ],
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: AppColors.surfaceSunken,
              borderRadius: BorderRadius.circular(R.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tl('يرجع الدين {0} على المشترك.', [_iqd(_amount)]), style: _explain),
                const SizedBox(height: Sp.x6),
                Text(tl('ينقص المبلغ من الصندوق — من حساب {0}.', [iso(_who)]), style: _explain),
              ],
            ),
          ),
        if (p.settlementNumber != null) ...[
          const SizedBox(height: Sp.sm),
          Text(
            tl('هذا التسديد ضمن تسوية #{0} — الإلغاء يُحسب في الحساب الحاليّ، والتسوية تبقى كما هي.', [p.settlementNumber]),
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

  /// إلغاءٌ لم يؤكّد الساس نتيجته: المدير يتحقّق من دين المشترك ثمّ يحسم — لا إعادة قبل الحسم.
  Widget _resolveBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _note(
          tl('الساس لم يؤكّد إرجاع الدين. افتح المشترك وانظر إلى دينه: إذا زاد {0} فالدين رجع، وإذا بقي كما هو فما رجع.', [_iqd(_amount)]),
          AppTone.warning,
          LucideIcons.triangleAlert300,
        ),
        const SizedBox(height: Sp.lg),
        _WideButton(
          label: tl('الدين رجع — سجّل الإلغاء'),
          filled: true,
          busy: _busy,
          onTap: () => _resolve(true),
        ),
        const SizedBox(height: Sp.sm),
        _WideButton(
          label: tl('ما رجع — التسديد كما كان'),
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

/// بطاقة اختيارٍ (راديو): المختارة بحدّ البراند وخلفيّته الخفيفة.
class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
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

/// زرّ عريض بارتفاع أزرار الشيت — المملوء للحسم «رجع الدين»، والمحدَّد لـ«ما رجع».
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
                ? AppColors.errorFill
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
