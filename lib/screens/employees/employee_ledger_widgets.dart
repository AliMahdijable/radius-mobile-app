import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/employee_ledger_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/ar_date.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../services/op_date.dart';
import 'employee_form_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «حركات الموظف» وراتبه (١٣ نوفمبر): لوحة «له / عليه» داخل «حساب الموظف»، ورقتا «حركة جديدة» و«كشف الراتب»، منتقي الموظف
/// (للإضافة السريعة)، وحقول الراتب في محرّر الموظف. كلّ رقمٍ من الخادم — الواجهة لا تحسب مالاً، والكشف يُصرف بما عُرض.

String _iqd(num v) => '$kCurrencyCode ${formatIQD(v)}';

/// المبلغ كما سيُحفظ: اختصار الآلاف يُطبَّق ولو لم يخرج المؤشّر من الحقل بعد (٢٥ ⇒ ٢٥٬٠٠٠ — كما يقول تلميح الحقل).
int ledgerAmountOf(TextEditingController c) => AmountShorthand.expand(AmountShorthand.parse(c.text));

/// «عليه 100,000» / «له 25,000» / «خصم 10,000» / null (لا شيء).
({String text, bool owes})? ledgerBalanceText(LedgerSummary? s) {
  if (s == null) return null;
  if (s.owesTotal > 0) return (text: tl('عليه {0}', [formatIQD(s.owesTotal)]), owes: true);
  if (s.duePending > 0) return (text: tl('له {0}', [formatIQD(s.duePending)]), owes: false);
  if (s.duePending < 0) return (text: tl('خصم {0}', [formatIQD(-s.duePending)]), owes: true);
  return null;
}

/// سببٌ مكتوب (٣ أحرف فأكثر) لإلغاءٍ — أو null إن تراجع.
Future<String?> askLedgerVoidReason(BuildContext context, {required String title, required String body, required String confirm}) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => _VoidReasonDialog(title: title, body: body, confirm: confirm),
  );
  if (reason == null) return null;
  if (reason.length < 3) {
    if (context.mounted) showSheetSnack(context, tl('اكتب سبب الإلغاء'), isError: true);
    return null;
  }
  return reason;
}

/// نافذة السبب تملك حقلها (يُتلَف معها بعد انتهاء حركة الإغلاق — لا قبلها).
class _VoidReasonDialog extends StatefulWidget {
  const _VoidReasonDialog({required this.title, required this.body, required this.confirm});
  final String title;
  final String body;
  final String confirm;
  @override
  State<_VoidReasonDialog> createState() => _VoidReasonDialogState();
}

class _VoidReasonDialogState extends State<_VoidReasonDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(widget.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.body, style: AppType.body(color: AppColors.textMid)),
          const SizedBox(height: Sp.md),
          TextField(
            key: const ValueKey('emp-ledger-void-reason'),
            controller: _ctrl,
            decoration: InputDecoration(hintText: tl('سبب الإلغاء')),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tl('تراجع'))),
        TextButton(
          key: const ValueKey('emp-ledger-void-confirm'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}

// ─────────────────────────── لوحة الحساب ───────────────────────────

/// لوحة «له / عليه» للموظف: الملخّص، «حركة جديدة» و«كشف الراتب»، ثمّ القروض والحركات والكشوف — كلٌّ في كرته، خمسة أسطرٍ
/// ثمّ «عرض المزيد» ([_LedgerList]).
/// المعالجات null ⇒ بلا أزرارها ([selfView]: الموظّف يرى حسابه قراءةً فقط؛ الإلغاء للمدير وحده).
class EmployeeLedgerPanel extends StatelessWidget {
  const EmployeeLedgerPanel({
    super.key,
    required this.account,
    this.selfView = false,
    this.onMove,
    this.onPayslip,
    this.onVoidMove,
    this.onVoidPayslip,
    this.companyKey,
  });
  final LedgerAccount account;
  final bool selfView;

  /// «حساب الموظّف بكلّ شركاته» (١١ ديسمبر): حسابه في شركةٍ أخرى من الحساب — للعرض وحده، و«عرض المزيد» للحركات منها (موجَّهٌ)؛
  /// كشوف رواتبها من صفحتها (لا تُوجَّه). null ⇒ المفتوحة كما كانت.
  final String? companyKey;
  final VoidCallback? onMove;
  final VoidCallback? onPayslip;
  final void Function(LedgerMove m)? onVoidMove;
  final void Function(LedgerPayslip s)? onVoidPayslip;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final a = account;
    final s = a.summary;
    final salary = s.salary.describe(formatIQD);
    final there = s.salary.elsewhere;
    final thereText = there == null ? null : '${there.where}: ${there.salary.describe(formatIQD) ?? ''}';
    final who = selfView ? tl('راتبك') : tl('الراتب');
    final salaryLine = thereText != null
        ? (salary != null ? tl('{0}: {1} · والثابت {2}', [who, salary, thereText]) : '$who $thereText')
        : salary != null
            ? '$who: $salary'
            : (selfView ? tl('بلا راتبٍ مضبوط') : tl('بلا راتب — يُضبط من «تعديل» الموظف'));
    final due = s.salary.dueCount;
    final latest = a.latestPaid;
    return Column(
      key: const ValueKey('emp-ledger-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.md),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.card),
            border: Border.all(color: AppColors.border),
          )),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _Figure(
                      valueKey: const ValueKey('emp-ledger-owes'),
                      label: selfView ? tl('عليك (سلف وقروض)') : tl('عليه (سلف وقروض)'),
                      value: _iqd(s.owesTotal),
                      color: s.owesTotal > 0 ? AppColors.error : AppColors.textHi,
                    ),
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: _Figure(
                      valueKey: const ValueKey('emp-ledger-due'),
                      label: s.duePending < 0
                          ? (selfView ? tl('خصومات لكشفك القادم') : tl('خصومات لكشفه القادم'))
                          : (selfView ? tl('لك في كشفك القادم') : tl('له في كشفه القادم')),
                      value: _iqd(s.duePending.abs()),
                      color: s.duePending > 0
                          ? AppColors.success
                          : s.duePending < 0
                              ? AppColors.error
                              : AppColors.textHi,
                    ),
                  ),
                ],
              ),
              if (s.owed > 0 && s.loansTotal > 0) ...[
                const SizedBox(height: Sp.x6),
                Text(tl('سلف وسحوبات {0} · قروض {1}', [formatIQD(s.owed), formatIQD(s.loansTotal)]), style: AppType.micro(color: AppColors.textLow)),
              ],
              const SizedBox(height: Sp.sm),
              Divider(height: 1, color: AppColors.border),
              const SizedBox(height: Sp.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      salaryLine,
                      key: const ValueKey('emp-ledger-salary'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                  ),
                  if (due > 0) ...[
                    const SizedBox(width: Sp.sm),
                    ToneChip(
                      key: const ValueKey('emp-ledger-salary-due'),
                      label: due == 1 ? tl('راتبٌ مستحقّ') : tl('{0} رواتب مستحقّة', [due]),
                      tone: AppTone.warning,
                      dense: true,
                    ),
                  ],
                ],
              ),
              if (onMove != null || onPayslip != null) ...[
                const SizedBox(height: Sp.md),
                Row(
                  children: [
                    if (onMove != null)
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('emp-ledger-move'),
                          onPressed: onMove,
                          icon: const Icon(LucideIcons.plus300, size: 16),
                          label: Text(tl('حركة جديدة'), maxLines: 1, overflow: TextOverflow.ellipsis),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.brand,
                            side: BorderSide(color: AppColors.brand),
                            minimumSize: const Size.fromHeight(46),
                            padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                          ),
                        ),
                      ),
                    if (onMove != null && onPayslip != null) const SizedBox(width: Sp.sm),
                    if (onPayslip != null)
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('emp-ledger-slip'),
                          onPressed: onPayslip,
                          icon: const Icon(LucideIcons.receiptText300, size: 16),
                          label: Text(tl('كشف الراتب'), maxLines: 1, overflow: TextOverflow.ellipsis),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.brand,
                            minimumSize: const Size.fromHeight(46),
                            padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (a.loans.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _LedgerList<LedgerLoan>(
            name: 'loans',
            title: tl('القروض'),
            account: a,
            items: a.loans,
            total: a.loans.length,
            idOf: (l) => l.id,
            row: (l) => _LedgerRow(
              icon: LucideIcons.landmark300,
              tone: AppTone.warning,
              title: tl('قرض {0}', [formatIQD(l.principal)]),
              details: [
                tl('القسط {0} مع كلّ راتب', [formatIQD(l.installment)])
              ],
              amount: _iqd(l.remaining),
              amountColor: AppColors.textHi,
              amountLabel: tl('المتبقّي'),
            ),
          ),
        ],
        if (a.movements.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _LedgerList<LedgerMove>(
            name: 'moves',
            title: tl('الحركات'),
            account: a,
            items: a.movements,
            total: a.movementsTotal,
            idOf: (m) => m.id,
            // الموظّف نفسه يرى ما حمله حسابه وحده (`/me`) — الأقدم عند مديره
            pager: selfView ? null : (offset, limit) => EmployeeLedgerApi.movements(s.employeeId, offset: offset, limit: limit, companyKey: companyKey),
            capNote: (n) => tl('هذه أحدث {0} حركة — الأقدم منها عند مديرك.', [n]),
            row: (m) => _LedgerRow(
              key: ValueKey('emp-ledger-move-${m.id}'),
              icon: ledgerKindIcon(m.kind),
              tone: m.isMinus ? AppTone.danger : AppTone.success,
              title: m.label,
              tag: m.voided ? tl('ملغاة') : null,
              details: [
                if (m.date != null) iqDateLabel(m.date),
                if (m.recordedAt != null) tl('سُجّلت {0}', [moveDayLabel(baghdadDayOf(m.recordedAt!))]),
                if (m.fromHand) tl('من النقد الذي بيده'),
                if (m.fromOwn) tl('من مال المدير الخاص'),
                if (m.byEmployee != null) tl('سجّلها {0}', [m.byEmployee]),
              ],
              note: m.voided ? (m.voidReason == null ? null : tl('سبب الإلغاء: {0}', [m.voidReason])) : m.note,
              amount: _iqd(m.amount),
              amountColor: m.isMinus ? AppColors.error : AppColors.success,
              faded: m.voided,
              onVoid: !m.voided && onVoidMove != null ? () => onVoidMove!(m) : null,
            ),
          ),
        ],
        if (a.payslips.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _LedgerList<LedgerPayslip>(
            name: 'slips',
            title: tl('كشوف الرواتب'),
            account: a,
            items: a.payslips,
            total: a.payslipsTotal,
            idOf: (p) => p.id,
            pager: selfView || companyKey != null ? null : (offset, limit) => EmployeeLedgerApi.payslips(s.employeeId, offset: offset, limit: limit),
            capNote: (n) => tl('هذه أحدث {0} كشف — الأقدم منها عند مديرك.', [n]),
            row: (p) => _LedgerRow(
              key: ValueKey('emp-ledger-slip-${p.id}'),
              icon: LucideIcons.receiptText300,
              tone: AppTone.brand,
              title: tl('كشف {0}{1}', [p.number, p.periodLabels.isEmpty ? '' : ' — ${p.periodLabels.join('، ')}']),
              tag: p.paid ? null : tl('ملغى'),
              details: [
                if (p.payDate != null) iqDateLabel(p.payDate),
                tl('المستحقّ {0}', [formatIQD(p.gross)]),
              ],
              // ما استُقطع ومن أين دُفع بسطرهما (لا يزاحمان التاريخ فيُقصّان بأضيق هاتف)، وسبب الإلغاء للملغى
              note: [
                if (p.deducted > 0) tl('استُقطع {0}', [formatIQD(p.deducted)]),
                if (p.fromHand) tl('من النقد الذي بيده'),
                if (p.fromOwn) tl('من مال المدير الخاص'),
                if (!p.paid && p.voidReason != null) tl('سبب الإلغاء: {0}', [p.voidReason]),
              ].join(' · '),
              amount: _iqd(p.net),
              amountColor: AppColors.textHi,
              faded: !p.paid,
              onVoid: onVoidPayslip != null && latest != null && latest.id == p.id ? () => onVoidPayslip!(p) : null,
            ),
          ),
        ],
        if (a.isEmpty && !selfView) ...[
          const SizedBox(height: Sp.sm),
          Text(tl('لا حركات بعد — سلفة، قرض، سحب، مكافأة، خصم أو تسديد تُسجَّل من «حركة جديدة».'), style: AppType.micro(color: AppColors.textLow)),
        ],
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, required this.color, this.valueKey});
  final String label;
  final String value;
  final Color color;
  final Key? valueKey;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textLow)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, key: valueKey, maxLines: 1, style: AppType.rowValue(color: color).copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
        ],
      );
}

// ─────────────────────────── قوائم اللوحة ───────────────────────────

/// كم سطراً تعرضه كلّ قائمةٍ في اللوحة أوّلاً، وكم تزيد كلّ ضغطة «عرض المزيد» — المالك ١٥ نوفمبر (صورة حساب موظف):
/// «حركات هنا تصميمها كلش مو صحيح وخلي القراءات اقصى شي ٥ قراءات ويكدر يحمل المزيد وحسن تصميمها».
const int kLedgerListStep = 5;

/// ما يُطلب من الخادم في كلّ صفحةٍ بعد ما حمله الحساب.
const int kLedgerListPage = 30;

/// أيقونة نوع الحركة.
IconData ledgerKindIcon(String kind) => switch (LedgerKind.of(kind)) {
      LedgerKind.advance => LucideIcons.banknote300,
      LedgerKind.loan => LucideIcons.landmark300,
      LedgerKind.withdraw => LucideIcons.wallet300,
      LedgerKind.bonus => LucideIcons.gift300,
      LedgerKind.deduction => LucideIcons.scissors300,
      LedgerKind.repayment => LucideIcons.handCoins300,
      null => LucideIcons.coins300,
    };

/// قائمةٌ في اللوحة (قروض · حركات · كشوف) — كرتٌ واحد بصفوفٍ يفصلها خطّ، لا صندوقٌ لكلّ سطر.
///
/// تعرض [kLedgerListStep] ثمّ «عرض المزيد» يزيدها خمسةً خمسة: ممّا حمله الحساب أوّلاً، ثمّ من الخادم صفحةً صفحة ([pager]).
/// بلا [pager] (الموظّف يرى حسابه) تقف عند ما حمله الحساب وتقول ذلك ([capNote]). حسابٌ جديد من الخادم (بعد حركةٍ أو إلغاءٍ
/// أو تحديث) يُسقط الصفحات الإضافيّة — قد تغيّرت — ويُعاد طلبها إن كان المدير يعرضها، فلا يرجع لخمسةٍ تحت يده.
class _LedgerList<T> extends StatefulWidget {
  const _LedgerList({
    super.key,
    required this.name,
    required this.title,
    required this.account,
    required this.items,
    required this.total,
    required this.idOf,
    required this.row,
    this.pager,
    this.capNote,
  });

  /// جزء مفاتيح الاختبار: `emp-ledger-<name>-more|less|count|retry|cap`.
  final String name;
  final String title;

  /// الحساب الذي جاءت منه [items]: تغيّره (لا تساويه) هو إشارة «قراءةٌ جديدة من الخادم».
  final LedgerAccount account;
  final List<T> items;

  /// العدد الكلّيّ عند الخادم (≥ ما حُمل).
  final int total;
  final int Function(T) idOf;
  final Widget Function(T) row;
  final Future<LedgerResult<LedgerPage<T>>> Function(int offset, int limit)? pager;

  /// سطرٌ تحت الكرت حين تقف القائمة عند ما حمله الحساب وعند الخادم أكثر (بلا [pager]).
  final String Function(int loaded)? capNote;

  @override
  State<_LedgerList<T>> createState() => _LedgerListState<T>();
}

class _LedgerListState<T> extends State<_LedgerList<T>> {
  /// كم سطراً طلب أن يرى.
  int _want = kLedgerListStep;

  /// صفحاتٌ من الخادم بعد ما حمله الحساب (كما وصلت — التكرار يُصفّى عند العرض).
  List<T> _extra = const [];

  /// العدد الكلّيّ كما قالته آخر صفحة (أحدث من عدد الحساب).
  int? _pagedTotal;
  bool _busy = false;
  bool _failed = false;

  /// يُبطل ردّاً وصل بعد حسابٍ أحدث.
  int _gen = 0;

  List<T> get _all {
    if (_extra.isEmpty) return widget.items;
    final seen = <int>{for (final x in widget.items) widget.idOf(x)};
    return [
      ...widget.items,
      for (final x in _extra)
        if (seen.add(widget.idOf(x))) x,
    ];
  }

  int _totalFor(int loaded) {
    final t = _pagedTotal ?? widget.total;
    return t < loaded ? loaded : t;
  }

  @override
  void didUpdateWidget(covariant _LedgerList<T> old) {
    super.didUpdateWidget(old);
    if (identical(old.account, widget.account)) return;
    _gen++;
    _extra = const [];
    _pagedTotal = null;
    _busy = false;
    _failed = false;
    if (old.account.summary.employeeId != widget.account.summary.employeeId) _want = kLedgerListStep;
    // كان يعرض أكثر ممّا يحمله الحساب ⇒ تُعاد صفحاته من الخادم (بلا setState: نحن داخل بناء الأب)
    if (_want > widget.items.length && widget.pager != null && widget.items.length < widget.total) _fetch(building: true);
  }

  Future<void> _fetch({bool building = false}) async {
    final pager = widget.pager;
    if (pager == null || _busy) return;
    final gen = _gen;
    void begin() {
      _busy = true;
      _failed = false;
    }

    building ? begin() : setState(begin);
    final r = await pager(widget.items.length + _extra.length, kLedgerListPage);
    if (!mounted || gen != _gen) return;
    setState(() {
      _busy = false;
      final page = r.data;
      if (page == null) {
        _failed = true;
        return;
      }
      _extra = [..._extra, ...page.items];
      // صفحةٌ فارغة = لا شيء بعد ما عندنا مهما قال العدّ (لا «عرض المزيد» يدور بلا نهاية)
      _pagedTotal = page.items.isEmpty ? _all.length : page.total;
    });
  }

  void _more() {
    final all = _all;
    final shown = _want < all.length ? _want : all.length;
    setState(() => _want = shown + kLedgerListStep);
    if (_want > all.length && all.length < _totalFor(all.length)) _fetch();
  }

  void _less() => setState(() => _want = kLedgerListStep);

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final all = _all;
    final shown = _want < all.length ? _want : all.length;
    final total = _totalFor(all.length);
    final canPage = widget.pager != null;
    final hasMore = shown < all.length || (canPage && all.length < total);
    final capped = !canPage && all.length < total && shown == all.length;
    final footer = _busy
        ? _foot(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brandAccent)),
                const SizedBox(width: Sp.sm),
                Text(tl('جارٍ التحميل…'), style: AppType.body(color: AppColors.textMid)),
              ],
            ),
          )
        : _failed
            ? _foot(
                key: ValueKey('emp-ledger-${widget.name}-retry'),
                onTap: _fetch,
                icon: LucideIcons.refreshCw300,
                label: tl('تعذّر تحميل المزيد — أعد المحاولة'),
                color: AppTone.danger.onSoft,
              )
            : hasMore
                ? _foot(
                    key: ValueKey('emp-ledger-${widget.name}-more'),
                    onTap: _more,
                    icon: LucideIcons.chevronDown300,
                    label: tl('عرض المزيد'),
                    color: AppColors.brandAccent,
                  )
                : shown > kLedgerListStep
                    ? _foot(
                        key: ValueKey('emp-ledger-${widget.name}-less'),
                        onTap: _less,
                        icon: LucideIcons.chevronUp300,
                        label: tl('عرض أقلّ'),
                        color: AppColors.textMid,
                      )
                    : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.xs),
          child: Row(
            children: [
              Expanded(
                child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
              ),
              // العدد حين في القائمة ما لا يظهر كلّه بخمسة
              if (total > kLedgerListStep)
                Text(
                  shown < total ? tl('{0} من {1}', [shown, total]) : '$total',
                  key: ValueKey('emp-ledger-${widget.name}-count'),
                  style: AppType.body(color: AppColors.textMid),
                ),
            ],
          ),
        ),
        const SizedBox(height: Sp.sm),
        // Material لا Container: لمسة «إلغاء» و«عرض المزيد» تُرى فوق لون الكرت
        Material(
          color: AppColors.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(R.card),
            side: BorderSide(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < shown; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.md, endIndent: Sp.md, color: AppColors.divider),
                widget.row(all[i]),
              ],
              if (footer != null) ...[
                Divider(height: 1, thickness: 1, color: AppColors.divider),
                footer,
              ],
            ],
          ),
        ),
        if (capped && widget.capNote != null) ...[
          const SizedBox(height: Sp.x6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.xs),
            child: Text(
              widget.capNote!(all.length),
              key: ValueKey('emp-ledger-${widget.name}-cap'),
              style: AppType.micro(color: AppColors.textLow),
            ),
          ),
        ],
      ],
    );
  }

  /// آخر سطرٍ في الكرت: «عرض المزيد» / «عرض أقلّ» / إعادة المحاولة — أو دوّارة التحميل ([child]).
  Widget _foot({Key? key, VoidCallback? onTap, IconData? icon, String? label, Color? color, Widget? child}) {
    return InkWell(
      key: key,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Center(
            child: child ??
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // «تعذّر تحميل المزيد — أعد المحاولة» يلتفّ بأضيق هاتف وخطٍّ مكبَّر
                    Flexible(
                      child: Text(label!,
                          maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppType.bodyBold(color: color)),
                    ),
                    const SizedBox(width: Sp.x6),
                    Icon(icon, size: 16, color: color),
                  ],
                ),
          ),
        ),
      ),
    );
  }
}

/// سطرٌ في قوائم اللوحة: مربّع أيقونةٍ بلون نوعه، العنوان (وشارة «ملغاة») وقبالته المبلغ، وتحته التفاصيل بخطٍّ يُقرأ، ثمّ
/// الملاحظة. «إلغاء» صغيرٌ هادئ تحت المبلغ (لا أحمر عريض ملاصق له — كان يُقرأ «إلغاء 50,000»).
class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    required this.amount,
    required this.amountColor,
    this.details = const [],
    this.note,
    this.tag,
    this.amountLabel,
    this.faded = false,
    this.onVoid,
  });
  final IconData icon;
  final AppTone tone;
  final String title;
  final String amount;
  final Color amountColor;

  /// التاريخ وما يليه — سطرٌ واحد يلتفّ عند الضيق.
  final List<String> details;

  /// ملاحظة الحركة (أو سبب إلغائها) — بسطرها.
  final String? note;

  /// شارةٌ بعد العنوان: «ملغاة» / «ملغى».
  final String? tag;

  /// كلمةٌ تحت المبلغ تقول ما هو («المتبقّي»).
  final String? amountLabel;
  final bool faded;
  final VoidCallback? onVoid;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final t = faded ? AppTone.neutral : tone;
    final info = details.where((x) => x.trim().isNotEmpty).join(' · ');
    final extra = (note ?? '').trim();
    const pad = Sp.sm + 2;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: Sp.md, end: Sp.md, top: pad),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1, bottom: pad),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: t.softBg, borderRadius: BorderRadius.circular(R.sm)),
              child: Icon(icon, size: 17, color: t.fill),
            ),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // المبلغ على سطر العنوان الأوّل ولو التفّ العنوان؛ ولا يأخذ أكثر من ثلثَي السطر (رقمٌ بتسع خاناتٍ يصغر ولا يفيض)
                LayoutBuilder(
                  builder: (context, box) => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        // Wrap: الشارة تنزل تحت العنوان حين يضيق السطر بدل أن تفيض
                        child: Wrap(
                          spacing: Sp.x6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              title,
                              // يلتفّ بأضيق هاتف وخطٍّ مكبَّر بدل أن يُقصّ («كشف 2 — 2026/10، 2026/11»)
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.rowValue(color: faded ? AppColors.textLow : AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                            ),
                            if (tag != null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(color: AppTone.danger.softBg, borderRadius: BorderRadius.circular(R.pill)),
                                child: Text(tag!, maxLines: 1, softWrap: false, style: AppType.microBold(color: AppTone.danger.onSoft)),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Sp.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: box.maxWidth * 0.66),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(
                            amount,
                            maxLines: 1,
                            style: AppType.rowValue(color: faded ? AppColors.textLow : amountColor).copyWith(
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              decoration: faded ? TextDecoration.lineThrough : null,
                              decorationColor: AppColors.textLow,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: pad),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (info.isNotEmpty)
                              Text(info, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid)),
                            if (extra.isNotEmpty) ...[
                              if (info.isNotEmpty) const SizedBox(height: 2),
                              Text(extra,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.body(color: faded ? AppColors.textMid : AppColors.textBody)),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (onVoid != null)
                      InkWell(
                        onTap: onVoid,
                        borderRadius: BorderRadius.circular(R.sm),
                        // مساحة اللمس تمتدّ لأسفل السطر (٣٢ نقطة) والكلمة على سطر التفاصيل
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(start: Sp.md, top: 2, bottom: pad + 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons.undo2300, size: 13, color: AppColors.textMid),
                              const SizedBox(width: Sp.xs),
                              Text(tl('إلغاء'), style: AppType.bodyStrong(color: AppColors.textMid)),
                            ],
                          ),
                        ),
                      )
                    else if (amountLabel != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: Sp.md, top: 2),
                        child: Text(amountLabel!, style: AppType.body(color: AppColors.textMid)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────── حركة جديدة ───────────────────────────

/// ورقة «حركة جديدة» على موظّفٍ بعينه. تُرجع نصّ النجاح («سُجّلت: سلفة 100,000 د.ع») أو null.
/// [owes] ما عليه الآن (لحدّ التسديد) إن عُرف.
Future<String?> showEmployeeMoveSheet(
  BuildContext context, {
  required int employeeId,
  required String name,
  double? owes,
  LedgerKind initialKind = LedgerKind.advance,
}) {
  return showAppSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => EmployeeMoveSheet(employeeId: employeeId, name: name, owes: owes, initialKind: initialKind),
  );
}

class EmployeeMoveSheet extends StatefulWidget {
  const EmployeeMoveSheet({super.key, required this.employeeId, required this.name, this.owes, this.initialKind = LedgerKind.advance});
  final int employeeId;
  final String name;
  final double? owes;
  final LedgerKind initialKind;
  @override
  State<EmployeeMoveSheet> createState() => _EmployeeMoveSheetState();
}

class _EmployeeMoveSheetState extends State<EmployeeMoveSheet> {
  late LedgerKind _kind = widget.initialKind;
  final _amountCtrl = TextEditingController();
  final _instCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _fromHand = false;

  /// «من مالي الخاص» للسلفة والقرض (٢٣ نوفمبر) — يُعرض للمدير حين يقول الخادم own_allowed.
  bool _fromOwn = false;
  bool _busy = false;

  bool get _ownAllowed => EmployeeLedgerState.gate.value?.ownAllowed ?? false;

  /// المصدر المرسَل: «من مالي الخاص» يُرسَل حين يُعرض وحده (لا يبقى مختاراً إن اختفى).
  String get _source => _fromOwn && _ownAllowed ? 'own' : (_fromHand ? 'hand' : 'box');

  /// مفتاحٌ واحد لهذه الورقة: إعادة الضغط أو انقطاع الشبكة لا يسجّلان الحركة مرّتين.
  final String _ref = EmployeeLedgerApi.newRef('m');

  /// «تحديد تاريخ الحركة» (١٠ ديسمبر — المالك: «ماكو تعين تاريخ لازم تفكر بي كيف تضمن التاريخ»): اليوم · أمس · يومٌ آخر — يومٌ ببغداد
  /// بلا ساعة. القدرة من «تاريخ العمليّة» نفسها ([OpDate.cap]: المدير ٣١ يوماً، الموظّف ٧ بصلاحيّة)، والخادم يحكم أخيراً.
  MoveDateMode _dateMode = MoveDateMode.today;
  String? _pickedDay;

  /// آخر تسويةٍ مسكّرة — تُسأل مرّةً حين يُختار يومٌ سابق (تنبيهٌ لا منع).
  EmpSettled? _settled;
  bool _settledAsked = false;

  @override
  void initState() {
    super.initState();
    OpDate.cap.addListener(_onCap);
    OpDate.refresh();
  }

  void _onCap() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    OpDate.cap.removeListener(_onCap);
    _amountCtrl.dispose();
    _instCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String get _today => baghdadDayOf(DateTime.now());

  /// يوم الحركة (اليوم ما لم تسمح القدرة بغيره).
  String get _moveDay => OpDate.cap.value.can ? moveDayOf(_dateMode, _pickedDay, _today) : _today;

  /// ما يمنع التسجيل من التاريخ — أو null.
  MoveDateProblem? get _dateProblem {
    final cap = OpDate.cap.value;
    return cap.can ? moveDateProblem(_dateMode, _pickedDay, cap.maxDays, _today) : null;
  }

  void _ensureSettled() {
    if (_settledAsked) return;
    _settledAsked = true;
    EmployeeLedgerApi.settled(widget.employeeId).then((s) {
      if (mounted && s != null) setState(() => _settled = s);
    });
  }

  void _chooseDate(MoveDateMode m) {
    if (_busy) return;
    setState(() {
      _dateMode = m;
      if (m == MoveDateMode.pick) _pickedDay ??= addDayStr(_today, -1);
    });
    if (m != MoveDateMode.today) _ensureSettled();
    if (m == MoveDateMode.pick) _pickDay();
  }

  Future<void> _pickDay() async {
    final cap = OpDate.cap.value;
    final today = _today;
    DateTime asDate(String d) {
      final p = d.split('-').map(int.parse).toList();
      return DateTime(p[0], p[1], p[2]);
    }

    final first = asDate(addDayStr(today, -cap.maxDays));
    final last = asDate(today);
    var initial = asDate(_pickedDay ?? addDayStr(today, -1));
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final d = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: last, helpText: tl('يوم الحركة'));
    if (d == null || !mounted) return;
    setState(() {
      _dateMode = MoveDateMode.pick;
      _pickedDay = ymdOf(d.year, d.month, d.day);
    });
  }

  int get _amount => ledgerAmountOf(_amountCtrl);
  int get _installment => ledgerAmountOf(_instCtrl);

  /// ما يمنع التسجيل الآن — أو null.
  String? get _problem {
    final a = _amount;
    final owes = widget.owes;
    if (a <= 0) return tl('اكتب المبلغ');
    if (_kind == LedgerKind.loan && _installment <= 0) return tl('اكتب قسط القرض');
    if (_kind == LedgerKind.loan && _installment > a) return tl('القسط أكبر من مبلغ القرض');
    if (_kind == LedgerKind.repayment && owes != null && a > owes) return tl('المبلغ أكبر ممّا عليه ({0})', [_iqd(owes)]);
    final dp = _dateProblem;
    if (dp == MoveDateProblem.incomplete) return tl('اختر يوم الحركة');
    if (dp != null) return tl('التاريخ خارج المسموح');
    return null;
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_problem != null || _busy) return;
    final amount = _amount;
    final kind = _kind;
    setState(() => _busy = true);
    final source = _source;
    final day = _moveDay;
    final today = _today;
    final r = await EmployeeLedgerApi.addMovement(
      widget.employeeId,
      kind: kind,
      amount: amount,
      source: source,
      installment: kind == LedgerKind.loan ? _installment : null,
      note: _noteCtrl.text,
      date: day != today ? day : null,
      clientRef: _ref,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر تسجيل الحركة'), isError: true);
      // «من مالي الخاص» لم يعد متاحاً ⇒ يُسأل الخادم من جديد، والاختيار للصندوق
      if ((r.code ?? '').startsWith('OWN_')) {
        setState(() => _fromOwn = false);
        EmployeeLedgerState.ensureFresh(force: true);
      }
      // التاريخ لم يعد مسموحاً (صلاحيّةٌ تغيّرت، مفتاحٌ أُطفئ) ⇒ القدرة من جديد واليوم
      if ((r.code ?? '').startsWith('OP_DATE_')) {
        setState(() => _dateMode = MoveDateMode.today);
        OpDate.refresh(force: true);
      }
      return;
    }
    Navigator.of(context).pop(tl('سُجّلت: {0} {1}{2}{3}', [
      kind.label,
      _iqd(amount),
      kind.needsSource && source == 'own' ? tl(' من مالك الخاص') : '',
      day != today ? tl(' · بتاريخ {0}', [moveDayLabel(day)]) : '',
    ]));
  }

  /// حقل «التاريخ»: شرائح بشكل «تاريخ العمليّة» وسطرٌ بما يحدث، وتنبيه التسوية المسكّرة. مطفأ للصفحة ⇒ لا شيء؛ بلا صلاحيّة ⇒ مقفل وسببه.
  Widget _moveDateField() {
    final cap = OpDate.cap.value;
    if (!cap.enabled) return const SizedBox.shrink();
    if (!cap.can) {
      return SheetSection(
        key: const ValueKey('emp-move-date-locked'),
        label: tl('التاريخ'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(children: [
              SheetQuickChip(label: tl('اليوم'), icon: LucideIcons.lock300, selected: false, enabled: false, onTap: () {}),
            ]),
            const SizedBox(height: Sp.x6),
            Text(tl('تسجيلها بتاريخٍ سابق يحتاج صلاحيةً من مديرك.'), style: AppType.muted(color: AppColors.textLow)),
          ],
        ),
      );
    }
    final today = _today;
    final day = _moveDay;
    final problem = _dateProblem;
    final String note;
    final Color noteColor;
    switch (problem) {
      case MoveDateProblem.incomplete:
        note = tl('اختر اليوم.');
        noteColor = AppColors.dangerOnSoft;
      case MoveDateProblem.future:
        note = tl('لا يُسجَّل تاريخٌ في المستقبل.');
        noteColor = AppColors.dangerOnSoft;
      case MoveDateProblem.tooOld:
        note = tl('أقدم تاريخٍ مسموح {0} للخلف.', [arDays(cap.maxDays)]);
        noteColor = AppColors.dangerOnSoft;
      case null:
        if (day == today) {
          note = tl('تُسجَّل بتاريخ اليوم.');
          noteColor = AppColors.textLow;
        } else {
          note = '${tl('تُسجَّل بتاريخ {0}', [moveDayLabel(day)])} — ${moveDateAfter(_kind, _source)}';
          noteColor = AppColors.brandOnSoft;
        }
    }
    final warn = problem == null ? closedSettlementNote(_kind, _source, day, today, _settled) : null;
    Widget chip(MoveDateMode m, String label, IconData icon) => SheetQuickChip(
          key: ValueKey('emp-move-date-${m.name}'),
          label: label,
          icon: icon,
          selected: _dateMode == m,
          enabled: !_busy,
          onTap: () => _chooseDate(m),
        );
    return SheetSection(
      key: const ValueKey('emp-move-date'),
      label: tl('التاريخ'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(spacing: 7, runSpacing: 7, children: [
            chip(MoveDateMode.today, tl('اليوم'), LucideIcons.clock300),
            chip(MoveDateMode.yesterday, tl('أمس'), LucideIcons.history300),
            chip(MoveDateMode.pick, tl('يومٌ آخر'), LucideIcons.calendarDays300),
          ]),
          if (_dateMode == MoveDateMode.pick && _pickedDay != null) ...[
            const SizedBox(height: Sp.sm),
            SheetBox(
              icon: LucideIcons.calendarDays300,
              child: InkWell(
                key: const ValueKey('emp-move-date-day'),
                onTap: _busy ? null : _pickDay,
                child: Row(children: [
                  Expanded(child: Text(moveDayLabel(_pickedDay!), style: AppType.input(), overflow: TextOverflow.ellipsis)),
                  Text(tl('تغيير'), style: AppType.label(color: AppColors.brandOnSoft)),
                ]),
              ),
            ),
          ],
          const SizedBox(height: Sp.x6),
          Text(note, key: const ValueKey('emp-move-date-note'), style: AppType.muted(color: noteColor)),
          if (warn != null) ...[
            const SizedBox(height: Sp.x6),
            Row(
              key: const ValueKey('emp-move-date-warn'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(LucideIcons.triangleAlert300, size: 13, color: AppColors.warningOnSoft),
                ),
                const SizedBox(width: 4),
                Expanded(child: Text(warn, style: AppType.muted(color: AppColors.warningOnSoft))),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// ما يحدث للنقد بهذا المصدر (المالك: «تنبه للحركه كيف تسجل بالنظام بدقة») — كالموقع حرفاً (moveSourceNote).
  String _sourceNote(int amount) {
    final amt = amount > 0 ? ' ${_iqd(amount)}' : '';
    final tail = _kind == LedgerKind.loan ? tl('ويُستقطع قسطه مع كلّ راتب') : tl('وتُستقطع من راتبه القادم');
    switch (_source) {
      case 'own':
        return tl('من مالك{0} — الصندوق و«تسوية مع الموظف» لا يتغيّران، {1}', [amt, tail]);
      case 'hand':
        return tl('يأخذها من النقد الذي جمعه{0} — يسلّمك أقلّ في «تسوية مع الموظف»، {1}', [amt, tail]);
      default:
        return tl('{0} من الصندوق{1} — ينقص متوقَّع «تسوية الحساب»، {2}', [_kind == LedgerKind.loan ? tl('يخرج') : tl('تخرج'), amt, tail]);
    }
  }

  /// خيارٌ من ثلاثة («من مالي الخاص» ظاهر): زرٌّ بعرض الورقة — لا تسع الثلاثة شريحةٌ واحدة على أضيق هاتف.
  Widget _moveSourceOption(String key, String label) {
    final on = _source == key;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.x6),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        button: true,
        child: Material(
          color: on ? AppColors.brandSoftBg : AppColors.surface,
          borderRadius: BorderRadius.circular(R.icon),
          child: InkWell(
            key: ValueKey('emp-move-src-$key'),
            borderRadius: BorderRadius.circular(R.icon),
            onTap: _busy
                ? null
                : () => setState(() {
                      _fromOwn = key == 'own';
                      _fromHand = key == 'hand';
                    }),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.icon),
                border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
              ),
              child: Row(
                children: [
                  Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                      size: 20, color: on ? AppColors.brand : AppColors.textLow),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.input(color: on ? AppColors.brand : AppColors.textBody)
                            .copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _kindButton(LedgerKind k) {
    final on = k == _kind;
    return Expanded(
      child: Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.icon),
        child: InkWell(
          key: ValueKey('emp-move-kind-${k.wire}'),
          onTap: _busy ? null : () => setState(() => _kind = k),
          borderRadius: BorderRadius.circular(R.icon),
          child: Ink(
            height: H.segment,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.icon),
              border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
            ),
            child: Center(
              child: Text(
                k.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.input(color: on ? AppColors.brand : AppColors.textBody).copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final problem = _problem;
    final a = _amount;
    const kinds = LedgerKind.values;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.banknote300,
        title: tl('حركة موظف'),
        subtitle: widget.name,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('emp-move-save'),
        label: _busy ? tl('جارٍ التسجيل...') : (problem ?? tl('تسجيل {0} — {1}', [_kind.label, _iqd(a)])),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: problem == null,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: tl('النوع'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  _kindButton(kinds[0]),
                  const SizedBox(width: Sp.sm),
                  _kindButton(kinds[1]),
                  const SizedBox(width: Sp.sm),
                  _kindButton(kinds[2]),
                ]),
                const SizedBox(height: Sp.sm),
                Row(children: [
                  _kindButton(kinds[3]),
                  const SizedBox(width: Sp.sm),
                  _kindButton(kinds[4]),
                  const SizedBox(width: Sp.sm),
                  _kindButton(kinds[5]),
                ]),
                const SizedBox(height: Sp.x6),
                Text(_kind.hint, key: const ValueKey('emp-move-hint'), style: AppType.muted(color: AppColors.textHint)),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('المبلغ'),
            child: SheetBox(
              focused: a > 0,
              child: AmountTextField(
                key: const ValueKey('emp-move-amount'),
                controller: _amountCtrl,
                enabled: !_busy,
                onValue: (_) => setState(() {}),
              ),
            ),
          ),
          if (_kind.needsSource) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('من أين يُدفع؟'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_ownAllowed)
                    Column(
                      key: const ValueKey('emp-move-sources'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _moveSourceOption('box', tl('من الصندوق')),
                        _moveSourceOption('hand', tl('من النقد الذي بيده')),
                        _moveSourceOption('own', tl('من مالي الخاص')),
                      ],
                    )
                  else
                    SheetSegmented(
                      key: const ValueKey('emp-move-source'),
                      labels: [tl('من الصندوق'), tl('من النقد الذي بيده')],
                      selectedIndex: _fromHand ? 1 : 0,
                      onSelect: (i) {
                        if (!_busy) setState(() => _fromHand = i == 1);
                      },
                    ),
                  const SizedBox(height: Sp.x6),
                  // كيف تُسجَّل (المالك: «تنبه للحركه كيف تسجل بالنظام بدقة»)
                  Text(_sourceNote(a), key: const ValueKey('emp-move-source-note'), style: AppType.muted(color: AppColors.textMid)),
                ],
              ),
            ),
          ],
          if (_kind == LedgerKind.loan) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('القسط (يُستقطع مع كلّ راتب)'),
              child: SheetBox(
                focused: _installment > 0,
                child: AmountTextField(
                  key: const ValueKey('emp-move-installment'),
                  controller: _instCtrl,
                  enabled: !_busy,
                  compact: true,
                  onValue: (_) => setState(() {}),
                ),
              ),
            ),
          ],
          if (_kind == LedgerKind.repayment && widget.owes != null) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('عليه الآن: {0}', [_iqd(widget.owes!)]), key: const ValueKey('emp-move-owes'), style: AppType.muted(color: AppColors.textMid)),
          ],
          if (OpDate.cap.value.enabled) ...[
            const SizedBox(height: Sp.lg),
            _moveDateField(),
          ],
          const SizedBox(height: Sp.lg),
          SheetNoteField(controller: _noteCtrl, hint: tl('ملاحظة (اختياريّ)'), maxLength: 300, enabled: !_busy),
        ],
      ),
    );
  }
}

// ─────────────── «تحديد تاريخ الحركة» (١٠ ديسمبر ٢٠٢٦) — نقيّة (كالموقع lib/employee-ledger.ts حرفاً) ───────────────
enum MoveDateMode { today, yesterday, pick }

enum MoveDateProblem { incomplete, future, tooOld }

String _two2(int n) => n.toString().padLeft(2, '0');

/// 'YYYY-MM-DD'.
String ymdOf(int y, int m, int d) => '$y-${_two2(m)}-${_two2(d)}';

/// يوم بغداد (UTC+3 بلا توقيتٍ صيفيّ) للحظة.
String baghdadDayOf(DateTime instant) {
  final b = OpDate.baghdadWall(instant);
  return ymdOf(b.year, b.month, b.day);
}

/// يومٌ ± n (أيّامٌ تقويميّة).
String addDayStr(String day, int n) {
  final p = day.split('-').map(int.parse).toList();
  final t = DateTime.utc(p[0], p[1], p[2] + n);
  return ymdOf(t.year, t.month, t.day);
}

final _dayRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// «2026/12/08».
String moveDayLabel(String day) => day.replaceAll('-', '/');

String moveDayOf(MoveDateMode m, String? picked, String today) => switch (m) {
      MoveDateMode.today => today,
      MoveDateMode.yesterday => addDayStr(today, -1),
      MoveDateMode.pick => picked != null && _dayRe.hasMatch(picked) ? picked : today,
    };

MoveDateProblem? moveDateProblem(MoveDateMode m, String? picked, int maxDays, String today) {
  if (m == MoveDateMode.today) return null;
  if (m == MoveDateMode.pick && (picked == null || !_dayRe.hasMatch(picked))) return MoveDateProblem.incomplete;
  final day = moveDayOf(m, picked, today);
  if (day.compareTo(today) > 0) return MoveDateProblem.future;
  if (day.compareTo(addDayStr(today, -(maxDays < 0 ? 0 : maxDays))) < 0) return MoveDateProblem.tooOld;
  return null;
}

/// التسوية التي يمسّها نقد الحركة: الصندوق (سلفة/قرض منه، تسديد) أو «تسوية مع الموظف» (من النقد الذي بيده، سحب)؛ بلا نقد ⇒ null.
String? settlementOfMove(LedgerKind kind, String source) {
  if (kind == LedgerKind.bonus || kind == LedgerKind.deduction) return null;
  if (kind == LedgerKind.withdraw) return 'hand';
  if (kind == LedgerKind.repayment) return 'box';
  if (source == 'own') return null;
  return source == 'hand' ? 'hand' : 'box';
}

/// ما يحدث بعد التسجيل بيومٍ سابق.
String moveDateAfter(LedgerKind kind, String source) =>
    settlementOfMove(kind, source) != null ? tl('وتُحسب بتقارير ذلك اليوم، والمبلغ يدخل التسوية المفتوحة الآن.') : tl('وتُحسب بتقارير ذلك اليوم.');

/// يوم الحركة (قبل اليوم) داخل آخر تسويةٍ مسكّرة لنقدها ⇒ سطر التنبيه، وإلّا null.
String? closedSettlementNote(LedgerKind kind, String source, String day, String today, EmpSettled? settled) {
  if (settled == null || day.compareTo(today) >= 0) return null;
  final which = settlementOfMove(kind, source);
  final cut = which == 'box'
      ? settled.box
      : which == 'hand'
          ? settled.hand
          : null;
  if (cut == null || day.compareTo(cut.day) > 0) return null;
  final name = which == 'box' ? tl('«تسوية الحساب»') : tl('«تسوية مع الموظف»');
  return cut.number != null
      ? tl('هذا اليوم ضمن {0} رقم {1} المسكّرة ({2}) — المبلغ يدخل التسوية المفتوحة الآن، والتقرير يحسبه بيومه.',
          [name, '${cut.number}', moveDayLabel(cut.day)])
      : tl('هذا اليوم ضمن {0} المسكّرة ({1}) — المبلغ يدخل التسوية المفتوحة الآن، والتقرير يحسبه بيومه.', [name, moveDayLabel(cut.day)]);
}

// ─────────────────────────── كشف الراتب ───────────────────────────

/// ورقة «كشف الراتب»: معاينةٌ طازجة من الخادم ← «صرف» بأرقامها نفسها. تُرجع نصّ النجاح أو null.
/// [canSkip]: المدير وحده يتخطّى راتباً استحقّ بلا صرف.
/// [initialSource]: مصدرٌ مختارٌ سلفاً في خطوة «من أين تدفع الراتب؟» (٢٦ نوفمبر — «اصرفه من النقد الذي بيده» من «تسوية مع الموظف»)
/// — يُختار فقط إن عرضه الخادم بين مصادره، والمدير يؤكّده بنفسه.
Future<String?> showEmployeePayslipSheet(BuildContext context,
    {required int employeeId, required String name, bool canSkip = false, String? initialSource}) {
  return showAppSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => EmployeePayslipSheet(employeeId: employeeId, name: name, canSkip: canSkip, initialSource: initialSource),
  );
}

class EmployeePayslipSheet extends StatefulWidget {
  const EmployeePayslipSheet({super.key, required this.employeeId, required this.name, this.canSkip = false, this.initialSource});
  final int employeeId;
  final String name;
  final bool canSkip;
  final String? initialSource;
  @override
  State<EmployeePayslipSheet> createState() => _EmployeePayslipSheetState();
}

class _EmployeePayslipSheetState extends State<EmployeePayslipSheet> {
  PayslipPreview? _pv;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  bool _fromHand = false;

  /// «صرف» ⇒ خطوة «من أين تدفع الراتب؟» (٢٣ نوفمبر) حين يرسل الخادم مصادرها، والمصدر الذي اختاره (لا اختيار مسبق).
  bool _step = false;
  String? _paySrc;
  final _noteCtrl = TextEditingController();

  /// مفتاح منع التكرار لهذه المعاينة: أرقامٌ جديدة ⇒ نيّةٌ جديدة، وإعادة الضغط على الأرقام نفسها ⇒ الكشف نفسه.
  String _ref = EmployeeLedgerApi.newRef('s');

  /// يُسقط ردّ معاينةٍ سبقتها أخرى (تبديلٌ سريع للفترات).
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _paySrc = widget.initialSource;
    _fromHand = widget.initialSource == 'hand';
    _load();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  /// [periods] null = ما يختاره الخادم (المستحقّة كلّها).
  Future<void> _load({List<String>? periods}) async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await EmployeeLedgerApi.previewPayslip(widget.employeeId, periods: periods);
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      if (r.data != null) {
        _pv = r.data;
        _ref = EmployeeLedgerApi.newRef('s');
        // المختار سلفاً ليس بين مصادر الخادم (أُطفئ أو لا يحقّ) ⇒ لا اختيار: يختار المدير بنفسه
        final src = _paySrc;
        if (src != null && r.data!.sources.isNotEmpty && !r.data!.sources.any((x) => x.key == src)) _paySrc = null;
      } else {
        _error = r.message ?? tl('تعذّر تجهيز الكشف');
      }
    });
    if (r.data == null && _pv != null && mounted) showSheetSnack(context, _error!, isError: true);
  }

  void _toggle(PayslipPeriod p) {
    final pv = _pv;
    if (pv == null || _loading || _busy) return;
    _load(periods: [
      for (final x in pv.periods)
        if (x.key == p.key ? !x.selected : x.selected) x.key,
    ]);
  }

  Future<void> _pay() async {
    final pv = _pv;
    if (pv == null || !pv.canPay || _busy || _loading) return;
    // «من أين يُدفع؟» (٢٣ نوفمبر — المالك: «بعد ما ينقر يخيره النظام من مالي الخاص او من الصندوق»): ما اختاره من مصادر الخادم —
    // صافٍ صفر ⇒ الصندوق (لا نقد يُدفع)؛ خادمٌ أقدم بلا مصادر ⇒ الاختيار القديم قبل الزرّ
    final source = pv.sources.isNotEmpty ? (pv.net > 0 ? _paySrc : 'box') : (_fromHand && pv.net > 0 ? 'hand' : 'box');
    if (source == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    final r = await EmployeeLedgerApi.payPayslip(widget.employeeId, pv, source: source, note: _noteCtrl.text, clientRef: _ref);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.of(context).pop(tl('صُرف كشف {0} — {1}{2}', [widget.name, _iqd(pv.net), source == 'own' && pv.net > 0 ? tl(' من مالك الخاص') : '']));
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر الصرف'), isError: true);
    // تغيّرت الأرقام ⇒ معاينةٌ جديدة بالاختيار نفسه (والمراجعة من جديد)؛ تغيّرت الفترات ⇒ من جديد
    if (r.code == 'STALE') {
      setState(() => _step = false);
      _load(periods: pv.selectedKeys);
    } else if (r.code == 'PERIOD_CHANGED') {
      setState(() => _step = false);
      _load();
    } else if ((r.code ?? '').startsWith('OWN_')) {
      // «من مالي الخاص» لم يعد متاحاً (أُطفئ، أو ليس لموظّف الصلاحيّة) ⇒ المصادر من جديد بلا اختيار
      setState(() => _paySrc = null);
      _load(periods: pv.selectedKeys);
    }
  }

  /// «من أين تدفع الراتب؟» — بعد «صرف»: مصادر الخادم بأثر كلٍّ منها، بلا اختيارٍ مسبق، وتحت المختار «كيف يُسجَّل في النظام» سطراً
  /// سطراً (المصروف، الاستقطاع، أثره على الصندوق). صافٍ صفر (المستحقّ كلّه استُقطع) ⇒ لا اختيار: ما يُسجَّل وحده.
  Widget _sourceStep(PayslipPreview pv) {
    final choose = pv.net > 0;
    PayoutSource? sel;
    for (final s in pv.sources) {
      if (choose ? s.key == _paySrc : s.key == 'box') sel = s;
    }
    if (!choose && sel == null && pv.sources.isNotEmpty) sel = pv.sources.first;
    return Opacity(
      opacity: _loading ? 0.55 : 1,
      child: Column(
        key: const ValueKey('emp-payslip-step-source'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(choose ? tl('من أين تدفع الراتب؟') : tl('صرف الكشف'), style: AppType.bodyBold(color: AppColors.textHi)),
          const SizedBox(height: 2),
          Text(
            tl('{0} يستلم {1} — المستحقّ {2}', [widget.name, _iqd(pv.net), _iqd(pv.gross < 0 ? 0 : pv.gross)]),
            key: const ValueKey('emp-payslip-step-net'),
            style: AppType.body(color: AppColors.textMid),
          ),
          const SizedBox(height: Sp.md),
          if (choose)
            for (final s in pv.sources) ...[
              _sourceOption(s),
              const SizedBox(height: Sp.sm),
            ]
          else ...[
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.md)),
              child: Text(tl('لا نقد يُدفع — المستحقّ كلّه استُقطع من سلفه وأقساطه.'), style: AppType.body(color: AppColors.textMid)),
            ),
            const SizedBox(height: Sp.sm),
          ],
          if (sel != null)
            Container(
              key: const ValueKey('emp-payslip-src-lines'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: Look.decor(BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: AppColors.border),
              )),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tl('كيف يُسجَّل في النظام'), style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: Sp.x6),
                  // كلّ سطرٍ يُقرأ كاملاً: يلتفّ ولا يُقصّ مهما ضاق الهاتف أو كبر الخطّ
                  for (final l in sel.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('•  $l', style: AppType.body(color: AppColors.textMid)),
                    ),
                ],
              ),
            )
          else
            Text(tl('اختر من أين تدفعه لترى كيف يُسجَّل.'),
                key: const ValueKey('emp-payslip-src-pick'), style: AppType.micro(color: AppColors.textLow)),
        ],
      ),
    );
  }

  Widget _sourceOption(PayoutSource s) {
    final on = _paySrc == s.key;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: on,
      button: true,
      child: Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        child: InkWell(
          key: ValueKey('emp-payslip-src-${s.key}'),
          borderRadius: BorderRadius.circular(R.lg),
          onTap: _busy ? null : () => setState(() => _paySrc = s.key),
          child: Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? 1.5 : 1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                    size: 22, color: on ? AppColors.brand : AppColors.textLow),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.label, style: AppType.bodyBold(color: AppColors.textHi)),
                      const SizedBox(height: 2),
                      Text(s.summary, style: AppType.body(color: AppColors.textMid)),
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

  Future<void> _skip(PayslipPeriod p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('تخطّي {0}', [p.label]), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        content: Text(tl('يُتخطّى هذا الراتب بلا صرف، ولن يظهر مستحقّاً بعدها.'), style: AppType.body(color: AppColors.textMid)),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(tl('تراجع'))),
          TextButton(onPressed: () => Navigator.of(c).pop(true), child: Text(tl('تخطٍّ'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final r = await EmployeeLedgerApi.skipPeriod(widget.employeeId, p.key);
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر التخطّي'), isError: true);
      return;
    }
    _load();
  }

  Widget _line(String label, String value, {bool strong = false, Color? color, Key? valueKey}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // سطران على الأكثر: تسميةٌ طويلة («عمولة العمليّات (تعذّر حسابها…)») تلتفّ ولا تزاحم المبلغ
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: strong ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textMid),
              ),
            ),
            const SizedBox(width: Sp.sm),
            Text(value,
                key: valueKey, style: strong ? AppType.bodyBold(color: color ?? AppColors.textHi) : AppType.body(color: color ?? AppColors.textHi)),
          ],
        ),
      );

  Widget _periodRow(PayslipPeriod p) {
    final lock = _loading || _busy;
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.x6),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: p.selected ? AppColors.brand : AppColors.controlBorder),
      )),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: ValueKey('emp-payslip-period-${p.key}'),
              borderRadius: BorderRadius.circular(R.md),
              onTap: lock ? null : () => _toggle(p),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: Sp.sm, end: Sp.md, top: Sp.sm, bottom: Sp.sm),
                child: Row(
                  children: [
                    Icon(p.selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                        size: 22, color: p.selected ? AppColors.brand : AppColors.textLow),
                    const SizedBox(width: Sp.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                          Text(
                            p.due ? tl('استحقّ {0}', [iqDateLabel(p.dueDate)]) : tl('يستحقّ {0} — صرفٌ مبكّر', [iqDateLabel(p.dueDate)]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.micro(color: AppColors.textMid),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Sp.sm),
                    Text(_iqd(p.amount), style: AppType.body(color: AppColors.textHi)),
                  ],
                ),
              ),
            ),
          ),
          if (widget.canSkip && p.due && !p.selected)
            TextButton(
              key: ValueKey('emp-payslip-skip-${p.key}'),
              onPressed: lock ? null : () => _skip(p),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textMid,
                minimumSize: const Size(44, 36),
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(tl('تخطٍّ')),
            ),
        ],
      ),
    );
  }

  Widget _body(PayslipPreview pv) {
    return Opacity(
      opacity: _loading ? 0.55 : 1,
      child: Column(
        key: const ValueKey('emp-payslip'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pv.periods.isNotEmpty) ...[
            Text(tl('الرواتب'), style: AppType.label()),
            const SizedBox(height: Sp.x6),
            for (final p in pv.periods) _periodRow(p),
            if (pv.lapsed > 0) Text(tl('وأقدم منها {0} راتباً لم يُصرف — لا يُعرض.', [pv.lapsed]), style: AppType.micro(color: AppColors.textLow)),
            const SizedBox(height: Sp.md),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            )),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pv.salarySum > 0) _line(tl('الراتب'), _iqd(pv.salarySum)),
                if (pv.commissionEnabled)
                  _line(
                    pv.commissionUnavailable
                        ? tl('عمولة العمليّات (تعذّر حسابها — تدخل الكشف القادم)')
                        : tl('عمولة العمليّات ({0} عمليّة كاملة)', [pv.commissionOps]),
                    pv.commissionUnavailable ? '—' : _iqd(pv.commissionSum),
                  ),
                if (pv.bonusSum > 0) _line(tl('مكافآت ({0})', [pv.bonusCount]), '+${_iqd(pv.bonusSum)}', color: AppColors.success),
                if (pv.deductionSum > 0) _line(tl('خصومات ({0})', [pv.deductionCount]), '-${_iqd(pv.deductionSum)}', color: AppColors.error),
                Divider(height: Sp.md, color: AppColors.border),
                _line(tl('المستحقّ — ينزل في المصاريف'), _iqd(pv.gross < 0 ? 0 : pv.gross),
                    strong: true, valueKey: const ValueKey('emp-payslip-gross')),
                if (pv.recover > 0) _line(tl('استقطاع السلف والسحوبات'), '-${_iqd(pv.recover)}', color: AppColors.error),
                for (final l in pv.loanTakes)
                  _line(tl('قسط قرض (المتبقّي {0})', [formatIQD(l.remaining)]), '-${_iqd(l.take)}', color: AppColors.error),
                Divider(height: Sp.md, color: AppColors.border),
                _line(tl('يستلم نقداً'), _iqd(pv.net), strong: true, valueKey: const ValueKey('emp-payslip-net')),
                if (pv.owed > pv.recover)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(tl('يبقى عليه {0} من السلف للكشف القادم.', [_iqd(pv.owed - pv.recover)]),
                        style: AppType.micro(color: AppColors.warning)),
                  ),
                if (pv.loansCount > 0 && pv.installmentSum == 0 && pv.salarySum == 0 && pv.commissionSum == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(tl('قسط القرض يُستقطع مع الراتب — لا قسط في كشفٍ بلا راتب.'), style: AppType.micro(color: AppColors.textLow)),
                  ),
              ],
            ),
          ),
          if (pv.canPay && pv.net > 0 && pv.sources.isEmpty) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('من أين يُدفع؟'),
              child: SheetSegmented(
                key: const ValueKey('emp-payslip-source'),
                labels: const ['من الصندوق', 'من النقد الذي بيده'],
                selectedIndex: _fromHand ? 1 : 0,
                onSelect: (i) {
                  if (!_busy) setState(() => _fromHand = i == 1);
                },
              ),
            ),
          ],
          if (pv.canPay) ...[
            const SizedBox(height: Sp.lg),
            SheetNoteField(controller: _noteCtrl, hint: tl('ملاحظة (اختياريّ)'), maxLength: 300, enabled: !_busy),
          ],
          if (!pv.canPay && pv.problem != null) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.md)),
              child: Text(pv.problem!, key: const ValueKey('emp-payslip-problem'), style: AppType.body(color: AppColors.textMid)),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final pv = _pv;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.receiptText300,
        title: tl('كشف الراتب'),
        subtitle: widget.name,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: pv == null
          ? null
          : _step && pv.sources.isNotEmpty
              ? SheetFooterBar(
                  key: const ValueKey('emp-payslip-confirm'),
                  label: _busy ? tl('جارٍ الصرف...') : tl('تأكيد الصرف'),
                  icon: LucideIcons.check300,
                  busy: _busy,
                  enabled: pv.canPay && !_loading && (pv.net <= 0 || _paySrc != null),
                  onPressed: _pay,
                  leading: SheetSecondaryButton(
                    key: const ValueKey('emp-payslip-back'),
                    label: tl('رجوع'),
                    onTap: _busy ? () {} : () => setState(() => _step = false),
                  ),
                )
              : SheetFooterBar(
                  key: const ValueKey('emp-payslip-pay'),
                  label: _busy
                      ? tl('جارٍ الصرف...')
                      : pv.canPay
                          ? tl('صرف — يستلم {0}', [_iqd(pv.net)])
                          : tl('لا شيء يُصرف الآن'),
                  icon: LucideIcons.check300,
                  busy: _busy,
                  enabled: pv.canPay && !_loading,
                  // مصادر من الخادم ⇒ «من أين تدفع الراتب؟» أوّلاً؛ خادمٌ أقدم ⇒ الصرف مباشرةً بالاختيار القديم
                  onPressed: pv.sources.isNotEmpty ? () => setState(() => _step = true) : _pay,
                ),
      body: pv != null
          ? (_step && pv.sources.isNotEmpty ? _sourceStep(pv) : _body(pv))
          : _loading
              ? const Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator()))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(_error ?? tl('تعذّر تجهيز الكشف'), style: AppType.body(color: AppColors.error)),
                    const SizedBox(height: Sp.md),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton(onPressed: _load, child: Text(tl('إعادة المحاولة'))),
                    ),
                  ],
                ),
    );
  }
}

// ─────────────────────────── منتقي الموظف (الإضافة السريعة) ───────────────────────────

/// «على أيّ موظف؟» — قائمة موظّفي الصفحة بملخّص كلٍّ منهم. تُرجع المختار أو null.
/// [employees] null ⇒ تُجلب هنا ([loader]، افتراضاً قائمة الخادم) بدوّارةٍ ثمّ القائمة. [excludeId]: المستعمل نفسه (صاحب
/// الصلاحيّة لا يسجّل على نفسه).
Future<LedgerSummary?> showEmployeePickSheet(
  BuildContext context, {
  List<LedgerSummary>? employees,
  Future<List<LedgerSummary>?> Function()? loader,
  int? excludeId,
  String title = 'حركة موظف',
}) {
  return showAppSheet<LedgerSummary>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => EmployeePickSheet(employees: employees, loader: loader, excludeId: excludeId, title: title),
  );
}

class EmployeePickSheet extends StatefulWidget {
  const EmployeePickSheet({super.key, this.employees, this.loader, this.excludeId, this.title = 'حركة موظف'});
  final List<LedgerSummary>? employees;
  final Future<List<LedgerSummary>?> Function()? loader;
  final int? excludeId;
  final String title;
  @override
  State<EmployeePickSheet> createState() => _EmployeePickSheetState();
}

class _EmployeePickSheetState extends State<EmployeePickSheet> {
  late List<LedgerSummary>? _rows = widget.employees;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (_rows == null) _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    final rows = await (widget.loader ?? EmployeeLedgerApi.list)();
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _failed = rows == null;
    });
  }

  Widget _row(LedgerSummary e) {
    final b = ledgerBalanceText(e);
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.x6),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      child: InkWell(
        key: ValueKey('emp-pick-${e.employeeId}'),
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => Navigator.of(context).pop(e),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  e.active ? e.displayName : tl('{0} (معطّل)', [e.displayName]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.bodyBold(color: e.active ? AppColors.textHi : AppColors.textLow),
                ),
              ),
              if (e.salaryDue) ...[
                const SizedBox(width: Sp.sm),
                ToneChip(label: tl('راتبٌ مستحقّ'), tone: AppTone.warning, dense: true),
              ],
              if (b != null) ...[
                const SizedBox(width: Sp.sm),
                Text(b.text, style: AppType.micro(color: b.owes ? AppColors.error : AppColors.success).copyWith(fontWeight: FontWeight.w700)),
              ],
              const SizedBox(width: Sp.sm),
              Icon(Icons.arrow_back_ios_new_rounded, size: 12, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final rows = _rows?.where((e) => e.employeeId != widget.excludeId).toList();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.users300,
        title: widget.title,
        subtitle: tl('اختر الموظف'),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: rows == null
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.lg),
              child: Center(
                child: _failed
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tl('تعذّر تحميل الموظفين الآن'), style: AppType.body(color: AppColors.textMid)),
                          const SizedBox(height: Sp.sm),
                          OutlinedButton(onPressed: _load, child: Text(tl('إعادة المحاولة'))),
                        ],
                      )
                    : const CircularProgressIndicator(),
              ),
            )
          : rows.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.lg),
                  child: Center(child: Text(tl('لا موظفين في هذه الصفحة بعد'), style: AppType.muted())),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final e in rows) _row(e)],
                ),
    );
  }
}

/// «حركة موظف» من الإضافة السريعة: «على أيّ موظف؟» ثمّ ورقة الحركة، ثمّ نصّ النجاح. [context] يبقى حيّاً بعد إغلاق الأوراق
/// (سياق الغلاف). true = سُجّلت حركة.
Future<bool> quickEmployeeMove(BuildContext context) async {
  final picked = await showEmployeePickSheet(context, excludeId: EmployeeLedgerState.gate.value?.account?.summary.employeeId);
  if (picked == null || !context.mounted) return false;
  final done = await showEmployeeMoveSheet(context, employeeId: picked.employeeId, name: picked.displayName, owes: picked.owesTotal);
  if (done == null || !context.mounted) return false;
  showSheetSnack(context, done, isError: false);
  return true;
}

// ─────────────────────────── حقول الراتب (محرّر الموظف) ───────────────────────────

/// حال حقول الراتب في محرّر الموظف (المدير وحده): تُحمَّل قيمه المحفوظة، و[save] يحفظ إن تغيّرت.
/// لم تُقرأ القيم ⇒ لا حقول ولا حفظ (لا نكتب فوق ما لم نقرأه).
class EmployeeSalaryForm {
  final amountCtrl = TextEditingController();
  bool weekly = false;
  int payDay = 1;
  String mode = 'salary';
  LedgerSalary _before = const LedgerSalary();

  /// الحقول تُعرض: الميزة مفتوحة، والمستعمل المدير، وقُرئ ضبط الموظّف (أو هو موظّفٌ جديد).
  bool shown = false;

  /// راتبه الثابت في صفحةٍ أخرى من صفحاته (ولا راتب له هنا) ⇒ سطرٌ يقول أين بدل الحقول، ولا حفظ من هنا.
  LedgerSalaryElsewhere? elsewhere;

  /// [employeeId] null = موظّفٌ جديد. يُرجع true إن صارت الحقول تُعرض.
  Future<bool> load(int? employeeId, {Future<LedgerMe?> Function()? me}) async {
    final who = await (me ?? EmployeeLedgerApi.me)();
    if (who == null || !who.isManager) return false;
    if (employeeId != null) {
      final r = await EmployeeLedgerApi.account(employeeId);
      final s = r.data?.summary.salary;
      if (s == null) return false;
      apply(s);
      elsewhere = s.configured ? null : s.elsewhere;
    }
    shown = true;
    return true;
  }

  /// يملأ الحقول من ضبطٍ محفوظ.
  void apply(LedgerSalary s) {
    _before = LedgerSalary(amount: s.amount, weekly: s.weekly, payDay: s.payDay, mode: s.mode);
    amountCtrl.text = s.amount == null || s.amount! <= 0 ? '' : AmountShorthand.format(s.amount!.round());
    weekly = s.weekly;
    payDay = _validDay(s.payDay, s.weekly);
    mode = s.mode;
  }

  static int _validDay(int d, bool weekly) => weekly ? (d >= 0 && d <= 6 ? d : 4) : (d >= 1 && d <= 28 ? d : 1);

  /// تبديل الدورة يضبط يوماً صالحاً لها (شهريّ ١–٢٨، أسبوعيّ ٠–٦).
  void setWeekly(bool w) {
    weekly = w;
    payDay = _validDay(payDay, w);
  }

  LedgerSalary read() {
    final a = ledgerAmountOf(amountCtrl);
    return LedgerSalary(amount: a > 0 ? a.toDouble() : null, weekly: weekly, payDay: payDay, mode: mode);
  }

  /// يحفظ إن تغيّر — null نجاح/لا تغيير، وإلّا رسالة الخادم.
  Future<String?> save(int? employeeId) async {
    if (!shown || employeeId == null || elsewhere != null) return null;
    final want = read();
    if (want.sameAs(_before)) return null;
    // بلا راتب وبلا عمولة ولم يكن له ضبطٌ ⇒ لا نداء
    if (want.amount == null && want.mode == 'salary' && _before.amount == null && _before.mode == 'salary') return null;
    final r = await EmployeeLedgerApi.setSalary(employeeId, want);
    if (r.ok) {
      _before = want;
      return null;
    }
    return r.message ?? tl('تعذّر حفظ الراتب');
  }

  void dispose() => amountCtrl.dispose();
}

/// حقول «راتب الموظف» — تُرسم حين [EmployeeSalaryForm.shown] وحده.
class EmployeeSalaryFields extends StatelessWidget {
  const EmployeeSalaryFields({super.key, required this.form, required this.onChanged});
  final EmployeeSalaryForm form;

  /// بعد كلّ تغيير (المضيف يعيد البناء ويمسح خطأه).
  final VoidCallback onChanged;

  static const _modes = ['salary', 'commission', 'both'];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (!form.shown) return const SizedBox.shrink();
    final there = form.elsewhere;
    if (there != null) {
      // راتبه الثابت في صفحةٍ أخرى من صفحاته: أين وكم — بلا حقول (الخادم يرفض راتباً ثانياً)
      return Container(
        key: const ValueKey('emp-salary-elsewhere'),
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.icon),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${there.salary.describe(formatIQD) ?? ''} — ${there.where}',
              style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: Sp.x6),
            Text(
              tl('للموظف راتبٌ واحد لكلّ صفحاته — يُعدَّل ويُصرف من تلك الصفحة.'),
              style: AppType.micro(color: AppColors.textMid),
            ),
          ],
        ),
      );
    }
    final days = form.weekly ? [for (var i = 0; i < 7; i++) i] : [for (var i = 1; i <= 28; i++) i];
    // ١٤ نوفمبر (المالك: «تصميم تعبان… حسّنه»): المبلغ حقلٌ بصندوقٍ ظاهر، ولكلّ اختيارٍ شرحه القصير تحته (شرح «طريقة الأجر» يتبع
    // المختار)، ومعادلة الكشف ملاحظةٌ ختاميّة — بدل فقرةٍ واحدة طويلة. المعنى كما كان.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EmpAmountField(
          fieldKey: const ValueKey('emp-salary-amount'),
          controller: form.amountCtrl,
          label: form.weekly ? tl('الراتب الأسبوعيّ') : tl('الراتب الشهريّ'),
          hint: tl('بلا راتب'),
          help: tl('اتركه فارغاً = بلا راتب.'),
          icon: LucideIcons.banknote300,
          tone: EmpTone.cash,
          onValue: (_) => onChanged(),
        ),
        const SizedBox(height: Sp.md),
        EmpFieldLabel(tl('يوم الصرف')),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: SheetSegmented(
                key: const ValueKey('emp-salary-cycle'),
                labels: [tl('شهريّ'), tl('أسبوعيّ')],
                selectedIndex: form.weekly ? 1 : 0,
                onSelect: (i) {
                  form.setWeekly(i == 1);
                  onChanged();
                },
              ),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              flex: 2,
              child: Container(
                height: H.segment,
                padding: const EdgeInsets.symmetric(horizontal: Sp.md),
                decoration: Look.decor(BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(R.icon),
                  border: Border.all(color: AppColors.border),
                )),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    key: const ValueKey('emp-salary-day'),
                    value: form.payDay,
                    isExpanded: true,
                    icon: Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textMid),
                    dropdownColor: AppColors.surface,
                    items: [
                      for (final d in days)
                        DropdownMenuItem<int>(
                          value: d,
                          child: Text(
                            form.weekly ? LedgerSalary.dow[d] : tl('يوم {0}', [d]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.input(color: AppColors.textHi),
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      form.payDay = v;
                      onChanged();
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
        EmpFieldHelp(tl('بهذا اليوم يجهز «كشف الراتب» في حسابه — لا يُصرف شيء تلقائيّاً.')),
        const SizedBox(height: Sp.md),
        EmpFieldLabel(tl('طريقة الأجر')),
        SheetSegmented(
          key: const ValueKey('emp-salary-mode'),
          labels: [tl('راتب'), tl('عمولة'), tl('الاثنان')],
          selectedIndex: _modes.indexOf(form.mode).clamp(0, 2),
          onSelect: (i) {
            form.mode = _modes[i];
            onChanged();
          },
        ),
        EmpFieldHelp(switch (form.mode) {
          'commission' => tl('العمولة وحدها: «ربح الموظف لكلّ عمليّة» عن عمليّاته الكاملة منذ آخر كشف.'),
          'both' => tl('الراتب + العمولة («ربح الموظف لكلّ عمليّة» عن عمليّاته الكاملة منذ آخر كشف).'),
          _ => tl('الراتب الثابت وحده.'),
        }),
        const SizedBox(height: Sp.md),
        EmpFormNote(
          icon: LucideIcons.info300,
          text: tl('الكشف = الراتب + المكافآت − السلف − قسط القرض − الخصومات، وتضغط «صرف» فينزل في المصاريف.'),
        ),
      ],
    );
  }
}
