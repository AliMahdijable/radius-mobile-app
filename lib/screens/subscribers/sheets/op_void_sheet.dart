import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/op_voids_api.dart';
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

/// «إلغاء إضافة دين/رصيد» (١٧ نوفمبر ٢٠٢٦ — المالك: «اضافة رصيد او دين بالخطا… لازم نخلي صلاحيه المدير يكدر يسوي هلشي») —
/// نافذة التأكيد.
///
/// الحركة الخاطئة تُلغى: يرجع رصيد المشترك كما كان قبلها، ويصحّ الصندوق (رصيدٌ نقداً — من حساب من استلمه) أو الصافي (تعويض) أو
/// «الديون الجديدة» (دين). ونتيجةٌ لم يؤكّدها الساس تُحسم هنا بعد أن يتحقّق المدير من رصيد المشترك.
///
/// القواعد كلّها بالخادم (`server/opVoids.js`): هذه تعرض ما يقوله وترسل ما رآه المدير في قائمته — [kind] و[amount] و[subscriber]
/// — ليطابقه الخادم بسطر الحركة [opId] قبل أيّ شيء. [currentBalance]: رصيد المشترك كما يعرضه السجلّ (موقَّع: سالبٌ = دين) —
/// للمعاينة «الآن ⇒ بعد الإلغاء»؛ null ⇒ الأثر وحده.
///
/// تُرجع `true` حين تغيّر شيء لتُحدَّث القائمة التي فُتحت منها.
Future<bool?> showOpVoidSheet(
  BuildContext context, {
  required int opId,
  required OpKind kind,
  String? creditKind,
  required num amount,
  required String subscriber,
  num? currentBalance,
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
    builder: (_) => _OpVoidSheet(
      opId: opId,
      kind: kind,
      creditKind: creditKind,
      amount: amount,
      subscriber: subscriber,
      name: name,
      currentBalance: currentBalance,
      company: company,
    ),
  );
}

String _iqd(num n) => '$kCurrencyCode ${formatIQD(n)}';

/// رصيدٌ موقَّع كما يُقرأ: «عليه 20,000 د.ع» · «له 5,000 د.ع» · «لا دين» (formatIQD يُسقط الإشارة — فالكلمة تحملها).
String opBalanceText(num n) {
  if (n.abs() < 0.5) return tl('لا دين');
  return n < 0 ? tl('عليه {0}', [_iqd(-n)]) : tl('له {0}', [_iqd(n)]);
}

String _when(DateTime? d) {
  if (d == null) return '—';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${iqDateOf(l)} · ${two(l.hour)}:${two(l.minute)}';
}

class _OpVoidSheet extends StatefulWidget {
  const _OpVoidSheet({
    required this.opId,
    required this.kind,
    required this.creditKind,
    required this.amount,
    required this.subscriber,
    this.name,
    required this.currentBalance,
    this.company,
  });
  final int opId;
  final OpKind kind;
  final String? creditKind;
  final num amount;
  final String subscriber;
  final String? name;
  final num? currentBalance;
  final String? company;

  @override
  State<_OpVoidSheet> createState() => _OpVoidSheetState();
}

class _OpVoidSheetState extends State<_OpVoidSheet> {
  OpVoidPreview? _p;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  int? _unknownId;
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
    final r = await OpVoidsApi.preview(widget.opId, company: widget.company);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _p = r.data;
      _error = r.data == null ? (r.message ?? tl('تعذّرت قراءة الحركة')) : null;
    });
  }

  int? get _resolveId {
    if (_unknownId != null) return _unknownId;
    final v = _p?.existing;
    return v != null && v.isUnknown ? v.voidId : null;
  }

  OpKind get _kind => _p?.kind ?? widget.kind;
  String? get _ck => _p?.creditKind ?? widget.creditKind;
  num get _amount => _p?.amount ?? widget.amount;
  num get _delta => _p?.balanceDelta ?? (_kind == OpKind.addDebt ? _amount : -_amount);
  String get _title => tl('إلغاء {0}', [opName(_kind, _ck)]);

  String get _who {
    final p = _p;
    if (p == null || p.originEmployeeId == null) return tl('المدير');
    return p.originUsername ?? tl('الموظّف');
  }

  bool get _showForm => !_loading && _error == null && _resolveId == null && (_p?.canVoid ?? false);

  void _close() => Navigator.of(context).pop(_dirty ? true : null);

  Future<void> _confirm() async {
    if (_p == null || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final r = await OpVoidsApi.run(
      opId: widget.opId,
      expectKind: widget.kind,
      expectAmount: widget.amount,
      expectSubscriber: widget.subscriber,
      reason: _reason.text,
      company: widget.company,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      SubscriberEvents.notifyChange();
      final nb = r.newBalance;
      showSheetSnack(
        context,
        r.duplicate
            ? tl('هذه الحركة ملغاة سابقاً')
            : tl('أُلغيت {0} {1}{2}', [opName(_kind, _ck), _iqd(_amount), nb != null ? tl(' — رصيد المشترك الآن: {0}', [opBalanceText(nb)]) : '']),
      );
      Navigator.of(context).pop(true);
      return;
    }
    if (r.code == 'OUTCOME_UNKNOWN' && r.voidId != null) {
      setState(() {
        _unknownId = r.voidId;
        _dirty = true;
      });
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر الإلغاء'), isError: true);
    if (r.code == 'OP_MISMATCH' || r.code == 'IN_PROGRESS' || r.code == 'NETWORK') {
      _dirty = true;
      await _load();
    }
  }

  Future<void> _resolve(bool applied) async {
    final id = _resolveId;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    final r = await OpVoidsApi.resolve(id, applied: applied, company: widget.company);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الحسم'), isError: true);
      return;
    }
    if (applied || r.corrected) SubscriberEvents.notifyChange();
    showSheetSnack(
      context,
      r.corrected
          ? tl('الرصيد كان قد تعدّل فعلاً — سُجّل الإلغاء')
          : applied
              ? tl('سُجّل الإلغاء')
              : tl('أُسقط الإلغاء — الحركة كما كانت'),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.undo2300,
        title: _title,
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
              enabled: true,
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
          _note(_error ?? tl('تعذّرت قراءة الحركة'), AppTone.danger, LucideIcons.circleAlert300),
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
      return _note(p.blockedMessage ?? tl('هذه الحركة لا تُلغى من هنا'), AppTone.neutral, LucideIcons.info300);
    }
    final cash = _kind == OpKind.addCredit && _ck == 'cash';
    final now = widget.currentBalance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetRowsGroup(rows: [
          SheetRowData(label: tl('الحركة'), value: opName(_kind, _ck)),
          SheetRowData(label: tl('المبلغ'), value: _iqd(_amount), strong: true),
          SheetRowData(label: cash ? tl('استلمه') : tl('سجّلها'), value: _who),
          SheetRowData(label: tl('التاريخ'), value: iso(_when(p.at))),
        ]),
        if (now != null) ...[
          const SizedBox(height: Sp.md),
          _BalanceLine(now: now, after: now + _delta),
        ],
        const SizedBox(height: Sp.lg),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.lg)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_kind == OpKind.addDebt) ...[
                Text(tl('ينقص دين المشترك {0} (إن كان سدّده يصبح له رصيد).', [_iqd(_amount)]), style: _explain),
                const SizedBox(height: Sp.x6),
                Text(tl('«الديون الجديدة» في التقرير تنقص {0}.', [_iqd(_amount)]), style: _explain),
              ] else ...[
                Text(tl('ينقص رصيد المشترك {0} (إذا كان صرفه يرجع ديناً عليه).', [_iqd(_amount)]), style: _explain),
                if (cash) ...[
                  const SizedBox(height: Sp.x6),
                  Text(tl('ينقص المبلغ من الصندوق — من حساب {0}.', [iso(_who)]), style: _explain),
                ],
                if (_ck == 'comp') ...[
                  const SizedBox(height: Sp.x6),
                  Text(tl('صافي الربح يرجع كما كان (التعويض يخرج منه).'), style: _explain),
                ],
              ],
            ],
          ),
        ),
        if (p.settlementNumber != null) ...[
          const SizedBox(height: Sp.sm),
          Text(
            tl('هذه الحركة ضمن تسوية #{0} — الإلغاء يُحسب في الحساب الحاليّ، والتسوية تبقى كما هي.', [p.settlementNumber]),
            style: AppType.muted().copyWith(height: 1.55),
          ),
        ],
        const SizedBox(height: Sp.lg),
        SheetNoteField(controller: _reason, hint: tl('السبب (اختياريّ)'), maxLength: 200, enabled: !_busy),
      ],
    );
  }

  TextStyle get _explain => AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.55, fontWeight: FontWeight.w500);

  Widget _resolveBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _note(
          tl('الساس لم يؤكّد تعديل رصيد المشترك. افتح المشترك وانظر إلى رصيده: إذا تغيّر {0} '
          '{1} فقد تعدّل الرصيد، وإن بقي كما هو فلم يتعدّل.', [_iqd(_amount), _kind == OpKind.addDebt ? tl('(نقص دينه)') : tl('(نقص رصيده)')]),
          AppTone.warning,
          LucideIcons.triangleAlert300,
        ),
        const SizedBox(height: Sp.lg),
        _WideButton(label: tl('تعدّل الرصيد — سجّل الإلغاء'), filled: true, busy: _busy, onTap: () => _resolve(true)),
        const SizedBox(height: Sp.sm),
        _WideButton(label: tl('لم يتعدّل — الحركة كما كانت'), filled: false, busy: _busy, onTap: () => _resolve(false)),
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
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: tone.onSoft)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(text, style: AppType.rowValue(color: tone.onSoft).copyWith(height: 1.6, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}

/// «رصيد المشترك: الآن ← بعد الإلغاء» — «بعد» ملوّنٌ بإشارته (دينٌ أحمر، رصيدٌ أخضر). يلتفّ ولا يُقصّ على أضيق هاتف.
class _BalanceLine extends StatelessWidget {
  const _BalanceLine({required this.now, required this.after});
  final num now;
  final num after;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final afterColor = after < -0.5 ? AppColors.error : (after > 0.5 ? AppColors.success : AppColors.textMid);
    return Container(
      key: const ValueKey('op-void-balance'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          Text(tl('رصيد المشترك:'), style: AppType.muted()),
          Text(opBalanceText(now), style: AppType.rowValue(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
          Icon(LucideIcons.arrowLeft300, size: 14, color: AppColors.textLow),
          Text(opBalanceText(after), style: AppType.rowValue(color: afterColor).copyWith(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// زرّ عريض بارتفاع أزرار الشيت — المملوء للحسم «تعدّل الرصيد»، والمحدَّد لـ«ما تعدّل».
class _WideButton extends StatelessWidget {
  const _WideButton({required this.label, required this.filled, required this.busy, required this.onTap});
  final String label;
  final bool filled;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = busy ? AppColors.textHint : (filled ? AppColors.onBrand : AppColors.textBody);
    return SizedBox(
      height: H.button,
      child: Material(
        color: busy ? AppColors.surfaceDisabled : (filled ? AppColors.errorFill : AppColors.surface),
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
              child: Text(label, style: AppType.button(color: fg), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
      ),
    );
  }
}
