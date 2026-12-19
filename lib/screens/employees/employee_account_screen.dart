import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/employee_ledger_api.dart';
import '../../api/employee_limits_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/employee_limits_card.dart';
import '../../widgets/merged_section.dart';
import 'employee_ledger_widgets.dart';
import 'employee_person.dart';
import 'employee_form_kit.dart';
import '../../core/widgets/money_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// حساب الموظّف مع مديره (٩ نوفمبر — «حدود الموظّف»): أرقام فترته، حدوده، المحجوز غير المؤكَّد، «تسوية مع الموظف»، وسجلّ تسوياته.
/// للمدير وحده (الخادم يرفض غيره بـMANAGER_ONLY).
///
/// «حركات الموظف» (١٣ نوفمبر): فوقها لوحة «له / عليه» (سلف، قروض، راتب) حين الميزة مفتوحة للصفحة ([ledger]) — يسجّل فيها
/// المدير أو موظّفٌ بصلاحيّة الرواتب (على غيره)، والإلغاء للمدير وحده. [limitsOn] false ⇒ اللوحة وحدها (صاحب الصلاحيّة لا
/// يرى حدود زميله ولا يسوّيه).
class EmployeeAccountScreen extends StatefulWidget {
  const EmployeeAccountScreen({super.key, required this.employeeId, required this.title, this.limitsOn = true, this.ledger});
  final int employeeId;
  final String title;

  /// حدوده وتسويته مع مديره تُعرض (المدير، والميزة مفتوحة).
  final bool limitsOn;

  /// «حركات الموظف» مفتوحة لهذه الصفحة: canWrite يسجّل ويصرف، canVoid يلغي (المدير وحده). null ⇒ الشاشة كما كانت.
  final ({bool canWrite, bool canVoid})? ledger;

  @override
  State<EmployeeAccountScreen> createState() => _EmployeeAccountScreenState();
}

class _EmployeeAccountScreenState extends State<EmployeeAccountScreen> {
  EmployeeLimitStatus? _s;
  String? _error;
  bool _loading = true;

  /// حساب «له / عليه» (حين [EmployeeAccountScreen.ledger]) — وسبب تعذّره.
  LedgerAccount? _a;
  String? _ledgerError;

  /// «حساب الموظّف بكلّ شركاته» (١١ ديسمبر): شركاته في الحساب (المفتوحة أوّلاً) حين له صفحاتٌ أخرى — null ⇒ الشاشة كما كانت.
  List<PersonCompany>? _person;
  int _personGen = 0;

  /// الشاشة داخل قسمٍ موجَّه لشركةٍ أخرى («كل الشركات») ⇒ بلا الجمع (صفحات الشخص من منظور المفتوحة وحدها).
  late final bool _routedHere;

  @override
  void initState() {
    super.initState();
    _routedHere = MergedSection.routeKeyOf(context) != null;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _s == null && _a == null;
      _error = null;
    });
    final results = await Future.wait<Object?>([
      widget.limitsOn ? EmployeeLimitsApi.get(widget.employeeId) : Future<Object?>.value(null),
      widget.ledger != null ? EmployeeLedgerApi.account(widget.employeeId) : Future<Object?>.value(null),
    ]);
    if (!mounted) return;
    final r = results[0] as LimitsResult<EmployeeLimitStatus>?;
    final l = results[1] as LedgerResult<LedgerAccount>?;
    setState(() {
      _loading = false;
      if (r != null) {
        _s = r.data ?? _s;
        _error = r.data == null ? (r.message ?? tl('تعذّر التحميل')) : null;
      }
      if (l != null) {
        _a = l.data ?? _a;
        _ledgerError = l.data == null ? (l.message ?? tl('تعذّر تحميل حساب الموظف')) : null;
      }
    });
    _loadPerson();
  }

  /// شركاته الأخرى (موجَّهةً بمفاتيحها) — بعد المفتوحة، ولا يؤخّرها؛ ردٌّ أقدم من آخر طلبٍ لا يُكتب.
  Future<void> _loadPerson() async {
    final s = _s;
    final gen = ++_personGen;
    if (s == null || !widget.limitsOn || _routedHere || s.pages.length < 2) {
      if (_person != null && mounted) setState(() => _person = null);
      return;
    }
    final p = await EmployeePerson.load(s, openAccount: _a, withLedger: widget.ledger != null);
    if (!mounted || gen != _personGen) return;
    setState(() => _person = p);
  }

  Future<void> _settlePerson() async {
    final p = _person;
    if (p == null) return;
    final done = await showEmployeePersonSettleSheet(context, name: _s?.displayName ?? widget.title, companies: p);
    if (done == true) {
      if (mounted) showSheetSnack(context, tl('سُوّي حساب الموظف — بدأت فترةٌ جديدة'), isError: false);
      _load();
    }
  }

  /// «ابدأ العدّ هنا» (١٣ ديسمبر — المالك: «تمام ابدي بالزر والسطر»): تأكيدٌ ثمّ بدء العدّ في شركته تلك من الآن بلا سقف (المفتوحة بلا
  /// مفتاح كما كانت، وغيرها موجَّهٌ بمفتاحها). ضغطةٌ واحدة جارية في كلّ لحظة.
  bool _starting = false;
  Future<void> _startCount(PersonCompany c) async {
    if (_starting) return;
    final ok = await showConfirmSheet(
      context,
      title: tl('ابدأ العدّ في «{0}»؟', [c.name]),
      message: tl('يبدأ حساب ما يستلمه {0} في هذه الشركة من الآن، بلا سقف. ما نفّذه قبل ذلك لا يُحسب، وتضبط السقف متى شئت دون أن يُصفَّر العدّ.', [_name]),
      confirmLabel: tl('ابدأ العدّ'),
      icon: LucideIcons.play300,
    );
    if (ok != true || !mounted) return;
    setState(() => _starting = true);
    final r = await EmployeeLimitsApi.startCounting(c.employeeId, companyKey: c.isOpen ? null : c.key);
    if (!mounted) return;
    setState(() => _starting = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر بدء العدّ — حاول بعد قليل'), isError: true);
      return;
    }
    showSheetSnack(context, tl('بدأ العدّ في «{0}»', [c.name]), isError: false);
    _load();
  }

  String get _name => _a?.summary.displayName ?? _s?.displayName ?? widget.title;

  Future<void> _newMove() async {
    final done = await showEmployeeMoveSheet(context, employeeId: widget.employeeId, name: _name, owes: _a?.summary.owesTotal);
    if (done == null) return;
    if (mounted) showSheetSnack(context, done, isError: false);
    _load();
  }

  Future<void> _openPayslip() async {
    final done = await showEmployeePayslipSheet(context, employeeId: widget.employeeId, name: _name, canSkip: widget.ledger?.canVoid ?? false);
    // تخطّي راتبٍ داخل الورقة يغيّر الحساب ولو أُغلقت بلا صرف
    if (done != null && mounted) showSheetSnack(context, done, isError: false);
    _load();
  }

  Future<void> _voidMove(LedgerMove m) async {
    final reason = await askLedgerVoidReason(
      context,
      title: tl('إلغاء {0}', [m.label]),
      body: tl('{0} {1} {2} — يُسجَّل الإلغاء بسببه ويعود أثرها على حسابه.', [m.label, kCurrencyCode, formatIQD(m.amount)]),
      confirm: tl('إلغاء الحركة'),
    );
    if (reason == null) return;
    final r = await EmployeeLedgerApi.voidMovement(widget.employeeId, m.id, reason);
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الإلغاء'), isError: true);
      return;
    }
    showSheetSnack(context, tl('أُلغيت الحركة'), isError: false);
    _load();
  }

  Future<void> _voidPayslip(LedgerPayslip p) async {
    final reason = await askLedgerVoidReason(
      context,
      title: tl('إلغاء كشف الراتب {0}', [p.number]),
      body: tl('يُحذف مصروفه من المصاريف وتعود استقطاعاته (السلف والأقساط) على الموظف.'),
      confirm: tl('إلغاء الكشف'),
    );
    if (reason == null) return;
    final r = await EmployeeLedgerApi.voidPayslip(widget.employeeId, p.id, reason);
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الإلغاء'), isError: true);
      return;
    }
    showSheetSnack(context, tl('أُلغي الكشف'), isError: false);
    _load();
  }

  Future<void> _editLimits() async {
    final s = _s;
    if (s == null) return;
    final saved = await showEmployeeLimitsSheet(context, employeeId: widget.employeeId, initial: s.limits, name: s.displayName);
    if (saved == true) _load();
  }

  Future<void> _settle() async {
    final done = await showEmployeeSettleSheet(context,
        employeeId: widget.employeeId, name: _s?.displayName ?? widget.title, canPaySalary: widget.ledger?.canWrite ?? false);
    if (done != null) {
      if (mounted) showSheetSnack(context, tl('سُوّي حساب الموظف — بدأت فترةٌ جديدة'), isError: false);
      _load();
    }
  }

  Future<void> _releaseHold(EmployeeLimitHold h) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('تحرير المبلغ المحجوز'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        content: Text(
          tl('عمليّة «{0}» ({1}) محجوزةٌ في سقف الموظف. حرّرها فقط إن تأكّدت أنّها لم تُنفَّذ أو أنّها ظهرت في السجلّ.', [h.opLabel, h.statusLabel]),
          style: AppType.body(color: AppColors.textMid),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(tl('إلغاء'))),
          TextButton(onPressed: () => Navigator.of(c).pop(true), child: Text(tl('تحرير'))),
        ],
      ),
    );
    if (ok != true) return;
    final r = await EmployeeLimitsApi.releaseHold(widget.employeeId, h.id, reason: tl('حرّره المدير'));
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر التحرير'), isError: true);
      return;
    }
    _load();
  }

  Future<void> _voidLatest(EmployeeSettlement st) async {
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('إلغاء التسوية {0}', [st.number ?? '']), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tl('تعود أرقام فترتها إلى الحساب الحاليّ.'), style: AppType.body(color: AppColors.textMid)),
            const SizedBox(height: Sp.md),
            TextField(controller: ctrl, decoration: InputDecoration(hintText: tl('سبب الإلغاء'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(), child: Text(tl('تراجع'))),
          TextButton(onPressed: () => Navigator.of(c).pop(ctrl.text.trim()), child: Text(tl('إلغاء التسوية'))),
        ],
      ),
    );
    ctrl.dispose();
    if (reason == null || reason.length < 3) return;
    final r = await EmployeeLimitsApi.voidSettlement(widget.employeeId, st.id, reason);
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الإلغاء'), isError: true);
      return;
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _s;
    final a = _a;
    final access = widget.ledger;
    final person = _person;
    // شركاته الأخرى التي تُسوّى من هنا (فترةٌ قائمة والتسوية الموجَّهة مفتوحة لها)، والتي فترتها قائمة وتُسوّى من صفحتها وحدها
    final otherSettle = person?.where((c) => !c.isOpen && c.settleable).toList() ?? const <PersonCompany>[];
    final otherAway = person?.where((c) => !c.isOpen && !c.settleable && c.status != null && c.status!.started).map((c) => '«${c.name}»').toList() ?? const <String>[];
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: Text(tl('حساب {0}', [widget.title]), style: AppType.title(color: AppColors.textHi)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : s == null && a == null
              ? Center(child: Text(_error ?? _ledgerError ?? tl('تعذّر التحميل'), style: AppType.body(color: AppColors.textMid)))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge * 2),
                    children: [
                      // «له / عليه»: سلفه وقروضه وراتبه — فوق حدوده وتسويته
                      if (access != null) ...[
                        if (person != null) ...[
                          Text(tl('له / عليه في «{0}»', [person.first.name]), style: AppType.bodyBold(color: AppColors.textHi)),
                          const SizedBox(height: Sp.sm),
                        ],
                        if (a != null)
                          EmployeeLedgerPanel(
                            account: a,
                            onMove: access.canWrite ? _newMove : null,
                            onPayslip: access.canWrite ? _openPayslip : null,
                            onVoidMove: access.canVoid ? _voidMove : null,
                            onVoidPayslip: access.canVoid ? _voidPayslip : null,
                          )
                        else
                          _Note(
                            key: const ValueKey('emp-ledger-unavailable'),
                            text: _ledgerError ?? tl('تعذّر تحميل حساب الموظف الآن — حاول بعد قليل'),
                            warn: true,
                          ),
                        // «حساب الموظّف بكلّ شركاته»: «له / عليه» في شركاته الأخرى — للعرض وحده (التسجيل والإلغاء من صفحتها)
                        for (final c in person ?? const <PersonCompany>[])
                          if (!c.isOpen && c.account != null) ...[
                            const SizedBox(height: Sp.xl),
                            Text(tl('له / عليه في «{0}»', [c.name]), style: AppType.bodyBold(color: AppColors.textHi)),
                            const SizedBox(height: Sp.sm),
                            EmployeeLedgerPanel(key: ValueKey('emp-ledger-co-${c.key}'), account: c.account!, companyKey: c.key),
                          ],
                        if (widget.limitsOn) ...[
                          const SizedBox(height: Sp.xl),
                          Text(tl('حدوده وتسويته معك'), style: AppType.bodyBold(color: AppColors.textHi)),
                          const SizedBox(height: Sp.sm),
                        ],
                      ],
                      if (widget.limitsOn && s == null)
                        _Note(text: _error ?? tl('تعذّر التحميل'), warn: true)
                      else if (s != null) ...[
                      if (!s.started)
                        _Note(text: s.limits.isEmpty
                            ? tl('لم تُضبط حدودٌ لهذا الموظف بعد — اضبط سقفاً أو ربحاً ليبدأ العدّ من الآن.')
                            : tl('يبدأ العدّ من لحظة ضبط الحدود.'))
                      else if (s.statusUnavailable)
                        // الخادم قرأ حدوده وتعذّرت أرقام حاله الآن ⇒ السبب لا أصفار (مراجعة المال ٧)؛ الحدود والتسوية باقيتان
                        _Note(
                          key: const ValueKey('emp-status-unavailable'),
                          text: s.note ?? tl('تعذّرت قراءة حال هذا الموظف الآن — حاول بعد قليل'),
                          warn: true,
                        )
                      else
                        EmployeeLimitsPanel(status: s, title: tl('الفترة الحاليّة')),
                      if (person != null) ...[
                        const SizedBox(height: Sp.md),
                        EmployeePersonCard(companies: person, onStartCount: _starting ? null : _startCount),
                      ],
                      const SizedBox(height: Sp.md),
                      _LimitsSummary(limits: s.limits, onEdit: _editLimits),
                      if (s.holds.isNotEmpty) ...[
                        const SizedBox(height: Sp.lg),
                        Text(tl('مبالغ محجوزة (غير مؤكَّدة)'), style: AppType.bodyBold(color: AppColors.textHi)),
                        const SizedBox(height: Sp.sm),
                        for (final h in s.holds)
                          _HoldTile(hold: h, onRelease: () => _releaseHold(h)),
                      ],
                      if (otherSettle.isNotEmpty) ...[
                        const SizedBox(height: Sp.lg),
                        FilledButton.icon(
                          key: const ValueKey('emp-settle-person'),
                          onPressed: _settlePerson,
                          icon: const Icon(LucideIcons.handCoins300, size: 18),
                          label: Text(tl('تسوية مع الموظف — كلّ الشركات'), maxLines: 1, overflow: TextOverflow.ellipsis),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.brand,
                            minimumSize: const Size.fromHeight(50),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                          ),
                        ),
                        if (s.started)
                          TextButton(
                            key: const ValueKey('emp-settle-open'),
                            onPressed: _settle,
                            child: Text(tl('تسوية «{0}» وحدها', [person!.first.name]), maxLines: 2, textAlign: TextAlign.center),
                          ),
                      ] else if (s.started) ...[
                        const SizedBox(height: Sp.lg),
                        FilledButton.icon(
                          key: const ValueKey('emp-settle-open'),
                          onPressed: _settle,
                          icon: const Icon(LucideIcons.handCoins300, size: 18),
                          label: Text(tl('تسوية مع الموظف')),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.brand,
                            minimumSize: const Size.fromHeight(50),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                          ),
                        ),
                      ],
                      if (otherAway.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: Sp.xs),
                          child: Text(tl('تسويته في {0} من صفحتها الآن.', [otherAway.join('، ')]),
                              key: const ValueKey('emp-settle-away'), style: AppType.micro(color: AppColors.textLow)),
                        ),
                      if (s.settlements.isNotEmpty) ...[
                        const SizedBox(height: Sp.lg),
                        Text(tl('التسويات السابقة'), style: AppType.bodyBold(color: AppColors.textHi)),
                        const SizedBox(height: Sp.sm),
                        for (final st in s.settlements)
                          _SettlementTile(
                            st: st,
                            onVoid: !st.voided && st.id == s.settlements.firstWhere((x) => !x.voided, orElse: () => st).id
                                ? () => _voidLatest(st)
                                : null,
                          ),
                      ],
                      ],
                    ],
                  ),
                ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, this.warn = false});
  final String text;
  final bool warn;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: warn ? AppColors.warning.withValues(alpha: 0.10) : AppColors.brandSoftBg,
          borderRadius: BorderRadius.circular(R.md),
          border: warn ? Border.all(color: AppColors.warning.withValues(alpha: 0.45)) : null,
        ),
        child: Text(text, style: AppType.body(color: warn ? AppColors.warning : AppColors.textMid)),
      );
}

class _LimitsSummary extends StatelessWidget {
  const _LimitsSummary({required this.limits, required this.onEdit});
  final EmployeeLimits limits;
  final VoidCallback onEdit;

  String _v(double? v, {String none = 'بلا حدّ'}) => v == null || v == 0 ? none : '$kCurrencyCode ${formatIQD(v)}';

  /// سطرٌ بأيقونةٍ بلونه: التسمية خافتة والقيمة بارزة (النصّ نفسه «التسمية: القيمة»).
  Widget _line(IconData icon, EmpTone tone, String label, String value) => Row(
        children: [
          EmpToneIcon(icon: icon, tone: tone, size: 26),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$label: ', style: AppType.body(color: AppColors.textMid)),
                TextSpan(text: value, style: AppType.bodyStrong(color: AppColors.textHi)),
              ]),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.md, Sp.xs, Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _line(LucideIcons.handCoins300, EmpTone.debt, tl('سقف الديون'), _v(limits.debtCap)),
                const SizedBox(height: Sp.x6),
                _line(LucideIcons.banknote300, EmpTone.cash, tl('سقف الإيرادات النقديّة'), _v(limits.cashCap)),
                const SizedBox(height: Sp.x6),
                _line(LucideIcons.coins300, EmpTone.profit, tl('ربح الموظف لكلّ عمليّة'), _v(limits.profitPerOp, none: tl('لا ربح'))),
              ],
            ),
          ),
          TextButton.icon(
            key: const ValueKey('emp-limits-edit'),
            onPressed: onEdit,
            icon: const Icon(LucideIcons.pencil300, size: 15),
            label: Text(tl('تعديل')),
          ),
        ],
      ),
    );
  }
}

class _HoldTile extends StatelessWidget {
  const _HoldTile({required this.hold, required this.onRelease});
  final EmployeeLimitHold hold;
  final VoidCallback onRelease;
  @override
  Widget build(BuildContext context) {
    final amount = [
      if (hold.cash > 0) tl('{0} نقداً', [formatIQD(hold.cash)]),
      if (hold.debt > 0) tl('{0} ديناً', [formatIQD(hold.debt)]),
    ].join(' · ');
    return Card(
      color: AppColors.surface,
      margin: const EdgeInsets.only(bottom: Sp.x6),
      child: ListTile(
        dense: true,
        title: Text('${hold.opLabel} — $amount', style: AppType.bodyBold(color: AppColors.textHi)),
        subtitle: Text(hold.statusLabel, style: AppType.micro(color: AppColors.warning)),
        trailing: TextButton(onPressed: onRelease, child: Text(tl('تحرير'))),
      ),
    );
  }
}

class _SettlementTile extends StatelessWidget {
  const _SettlementTile({required this.st, this.onVoid});
  final EmployeeSettlement st;
  final VoidCallback? onVoid;
  @override
  Widget build(BuildContext context) {
    final d = st.cutAt;
    return Card(
      color: AppColors.surface,
      margin: const EdgeInsets.only(bottom: Sp.x6),
      child: ListTile(
        dense: true,
        title: Text(
          tl('تسوية {0}{1}{2}', [st.number ?? '', d != null ? ' — ${d.day}/${d.month}' : '', st.voided ? tl(' (ملغاة)') : '']),
          style: AppType.bodyBold(color: st.voided ? AppColors.textLow : AppColors.textHi),
        ),
        subtitle: Text(
          tl('نقد {0} · '
          '{1} · '
          '{2} عمليّة · ربح {3}', [formatIQD(st.cashIn), st.openDebt != null ? tl('ديونه المفتوحة وقتها {0}', [formatIQD(st.openDebt!)]) : st.openDebtUnavailable ? tl('ديونه المفتوحة وقتها —') : tl('دين {0}', [formatIQD(st.debtOut)]), st.opsCount, formatIQD(st.profit)]),
          style: AppType.micro(color: AppColors.textMid),
        ),
        trailing: onVoid == null ? null : TextButton(onPressed: onVoid, child: Text(tl('إلغاء'))),
      ),
    );
  }
}

/// الحقول الثلاثة (المدير وحده) — في محرّر الموظف وفي شيت «تعديل الحدود». فارغ/صفر = بلا حدّ.
class EmployeeLimitsFields extends StatelessWidget {
  const EmployeeLimitsFields({
    super.key,
    required this.debtCtrl,
    required this.cashCtrl,
    required this.profitCtrl,
    required this.onChanged,
  });
  final TextEditingController debtCtrl;
  final TextEditingController cashCtrl;
  final TextEditingController profitCtrl;
  final VoidCallback onChanged;

  static EmployeeLimits read(TextEditingController d, TextEditingController c, TextEditingController p) {
    double? v(TextEditingController t) {
      final n = AmountShorthand.parse(t.text);
      return n > 0 ? n.toDouble() : null;
    }

    return EmployeeLimits(debtCap: v(d), cashCap: v(c), profitPerOp: v(p));
  }

  static String initialText(double? v) => v == null || v <= 0 ? '' : AmountShorthand.format(v.round());

  @override
  Widget build(BuildContext context) {
    // ١٤ نوفمبر (المالك: «تصميم تعبان… حسّنه»): كلّ مبلغٍ حقلٌ بصندوقٍ ظاهر وأيقونةٍ بلونه، وشرحه القصير تحته هو — لا نصّ عارٍ
    // ولا فقرةٌ واحدة تشرح الثلاثة. المعنى كما كان حرفاً بحرف، مقسوماً على حقوله.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EmpAmountField(
          fieldKey: const ValueKey('emp-limit-debt'),
          controller: debtCtrl,
          label: tl('سقف الديون'),
          hint: tl('بلا حدّ'),
          help: tl('ديونه المفتوحة عند المشتركين. بعده: لا بيع ولا تفعيل بالآجل ولا إضافة دين. تنقص حين يسدّدون، والتسوية لا تصفّرها.'),
          icon: LucideIcons.handCoins300,
          tone: EmpTone.debt,
          allowExact: true,
          onValue: (_) => onChanged(),
        ),
        const SizedBox(height: Sp.md),
        EmpAmountField(
          fieldKey: const ValueKey('emp-limit-cash'),
          controller: cashCtrl,
          label: tl('سقف الإيرادات النقديّة'),
          hint: tl('بلا حدّ'),
          help: tl('النقد الذي بيده. بعده: لا تفعيل نقديّ ولا بيع نقداً ولا استلام دين حتى تسوّي حسابه.'),
          icon: LucideIcons.banknote300,
          tone: EmpTone.cash,
          allowExact: true,
          onValue: (_) => onChanged(),
        ),
        const SizedBox(height: Sp.md),
        EmpAmountField(
          fieldKey: const ValueKey('emp-limit-profit'),
          controller: profitCtrl,
          label: tl('ربح الموظف لكلّ عمليّة'),
          hint: tl('لا ربح'),
          help: tl('عن كلّ عمليّةٍ كاملة: تفعيل نقديّ كامل، بيع نقداً، أو تسديد يصفّر الدين.'),
          icon: LucideIcons.coins300,
          tone: EmpTone.profit,
          allowExact: true,
          onValue: (_) => onChanged(),
        ),
      ],
    );
  }
}

/// شيت «تعديل الحدود» للموظّف — يحفظ بنفسه ويُرجع true عند الحفظ.
Future<bool?> showEmployeeLimitsSheet(BuildContext context, {required int employeeId, required EmployeeLimits initial, required String name}) {
  return showAppSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _LimitsSheet(employeeId: employeeId, initial: initial, name: name),
  );
}

class _LimitsSheet extends StatefulWidget {
  const _LimitsSheet({required this.employeeId, required this.initial, required this.name});
  final int employeeId;
  final EmployeeLimits initial;
  final String name;
  @override
  State<_LimitsSheet> createState() => _LimitsSheetState();
}

class _LimitsSheetState extends State<_LimitsSheet> {
  late final _d = TextEditingController(text: EmployeeLimitsFields.initialText(widget.initial.debtCap));
  late final _c = TextEditingController(text: EmployeeLimitsFields.initialText(widget.initial.cashCap));
  late final _p = TextEditingController(text: EmployeeLimitsFields.initialText(widget.initial.profitPerOp));
  bool _saving = false;

  @override
  void dispose() {
    _d.dispose();
    _c.dispose();
    _p.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final r = await EmployeeLimitsApi.put(widget.employeeId, EmployeeLimitsFields.read(_d, _c, _p));
    if (!mounted) return;
    setState(() => _saving = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر حفظ الحدود'), isError: true);
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.gauge300,
        title: tl('حدود الموظف'),
        subtitle: widget.name,
        onClose: _saving ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _saving ? tl('جارٍ الحفظ...') : tl('حفظ'),
        icon: LucideIcons.save300,
        busy: _saving,
        onPressed: _save,
      ),
      body: EmployeeLimitsFields(debtCtrl: _d, cashCtrl: _c, profitCtrl: _p, onChanged: () {}),
    );
  }
}

/// شيت «تسوية مع الموظف»: معاينةٌ طازجة ← تأكيد بالحدّ والأرقام نفسها. يُرجع السند المحفوظ أو null.
/// [canPaySalary]: يسجّل ويصرف بدفتره (المدير أو صاحب صلاحيّة الرواتب) ⇒ «راتبه المستحقّ» و«اصرفه من النقد الذي بيده».
Future<EmployeeSettlement?> showEmployeeSettleSheet(BuildContext context,
    {required int employeeId, required String name, bool canPaySalary = false}) {
  return showAppSheet<EmployeeSettlement>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => EmployeeSettleSheet(employeeId: employeeId, name: name, canPaySalary: canPaySalary),
  );
}

class EmployeeSettleSheet extends StatefulWidget {
  const EmployeeSettleSheet({super.key, required this.employeeId, required this.name, this.canPaySalary = false});
  final int employeeId;
  final String name;
  final bool canPaySalary;
  @override
  State<EmployeeSettleSheet> createState() => _EmployeeSettleSheetState();
}

class _EmployeeSettleSheetState extends State<EmployeeSettleSheet> {
  SettlementPreview? _p;
  String? _error;
  bool _loading = true;
  bool _submitting = false;
  final _note = TextEditingController();
  String _key = _newKey();

  /// «راتبه المستحقّ» (٢٦ نوفمبر — كالموقع): راتبٌ حلّ ولم يُصرف — يُصرف من النقد الذي بيده قبل التسوية. null ⇒ لا صندوق.
  SalaryDueRow? _dueRow;

  static String _newKey() => 'el${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final dueF = widget.canPaySalary ? EmployeeLedgerApi.salaryDue() : Future<SalaryDue?>.value(null);
    final r = await EmployeeLimitsApi.preview(widget.employeeId);
    final due = await dueF;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _p = r.data;
      _error = r.data == null ? (r.message ?? tl('تعذّرت المعاينة')) : null;
      _key = _newKey();
      _dueRow = due?.of(widget.employeeId);
    });
  }

  /// «اصرفه من النقد الذي بيده»: كشف راتبه ومصدر «النقد الذي بيده» مختارٌ سلفاً (يؤكّده المدير) ⇒ يُخصم صافيه ممّا يسلّمه، ثمّ
  /// معاينةٌ جديدة فتكمل التسوية بالباقي (الأرقام القديمة لا تُرسل — المفتاح يتجدّد).
  Future<void> _paySalary() async {
    final done = await showEmployeePayslipSheet(context, employeeId: widget.employeeId, name: widget.name, initialSource: 'hand');
    if (done == null || !mounted) return;
    showSheetSnack(context, done, isError: false);
    _load();
  }

  Widget _salaryDueBox(SalaryDueRow d) => Container(
        key: const ValueKey('emp-settle-salary-due'),
        margin: const EdgeInsets.only(bottom: Sp.sm),
        padding: const EdgeInsets.all(Sp.sm),
        decoration: BoxDecoration(
          color: AppColors.warningSoftBg,
          border: Border.all(color: AppColors.warningSoftBorder),
          borderRadius: BorderRadius.circular(R.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(tl('راتبه المستحقّ — {0}', [d.when]),
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.warningOnSoft)),
                ),
                const SizedBox(width: Sp.sm),
                Text('$kCurrencyCode ${formatIQD(d.dueAmount)}',
                    key: const ValueKey('emp-settle-salary-due-amount'), style: AppType.bodyBold(color: AppColors.warningOnSoft)),
              ],
            ),
            const SizedBox(height: Sp.sm),
            OutlinedButton(
              key: const ValueKey('emp-settle-pay-salary'),
              onPressed: _submitting ? null : _paySalary,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.warningOnSoft,
                side: BorderSide(color: AppColors.warning),
                minimumSize: const Size.fromHeight(42),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
              ),
              child: Text(tl('اصرفه من النقد الذي بيده'), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(height: 4),
            Text(tl('يُخصم صافيه من النقد الذي يسلّمه، ثمّ تكمل التسوية بالباقي.'), style: AppType.micro(color: AppColors.textMid)),
          ],
        ),
      );

  Future<void> _confirm() async {
    final p = _p;
    if (p == null) return;
    setState(() => _submitting = true);
    final r = await EmployeeLimitsApi.settle(widget.employeeId, p, note: _note.text, idempotencyKey: _key);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (r.ok) {
      Navigator.of(context).pop(r.data);
      return;
    }
    if (r.code == 'STALE' || r.code == 'HEAD_CHANGED') {
      showSheetSnack(context, r.message ?? tl('تغيّرت الأرقام — راجعها من جديد'), isError: true);
      _load();
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّرت التسوية'), isError: true);
  }

  /// سطر مبلغ؛ sum = null ⇒ «—» (قراءةٌ تعذّرت لا تُعرض صفراً).
  Widget _line(String label, double? sum, int count, {bool strong = false, Key? valueKey}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(child: Text(count > 0 ? '$label ($count)' : label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid))),
            Text(sum == null ? '—' : '$kCurrencyCode ${formatIQD(sum)}',
                key: valueKey, style: strong ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textHi)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = _p;
    MoneyCount b(String k) => p?.breakdown[k] ?? const MoneyCount(0, 0);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.handCoins300,
        title: tl('تسوية مع الموظف'),
        subtitle: widget.name,
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: p == null
          ? null
          : SheetFooterBar(
              label: _submitting ? tl('جارٍ التسوية...') : tl('تأكيد التسوية — تصفير النقد'),
              icon: LucideIcons.check300,
              busy: _submitting,
              onPressed: _confirm,
            ),
      body: _loading
          ? const Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator()))
          : p == null
              ? Text(_error ?? tl('تعذّرت المعاينة'), style: AppType.body(color: AppColors.error))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(tl('النقد الذي يسلّمه الموظف'), style: AppType.micro(color: AppColors.textLow)),
                    moneyText('$kCurrencyCode ${formatIQD(p.toHandOver ?? p.cashIn)}',
                        key: const ValueKey('emp-settle-cash'), style: AppType.amount(color: AppColors.textHi)),
                    const SizedBox(height: Sp.sm),
                    // «حركات الموظف»: ما أخذه من النقد الذي بيده يُطرح ممّا يسلّمه (سحب، سلفة أو راتب من يده)
                    if ((p.handTaken ?? 0) != 0) ...[
                      _line(tl('النقد الذي استلمه'), p.cashIn, 0),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                                child: Text(p.handExpenses > 0 ? tl('أخذ منه (سحب، سلفة، راتب، صرفيّات)') : tl('أخذ منه (سحب، سلفة، راتب)'),
                                    maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid))),
                            Text('$kCurrencyCode -${formatIQD(p.handTaken!)}', key: const ValueKey('emp-settle-hand-taken'), style: AppType.body(color: AppColors.error)),
                          ],
                        ),
                      ),
                      // «من أين دُفع المبلغ؟» (١٩ ديسمبر): منها صرفيّاتٌ دفعها من النقد الذي بيده
                      if (p.handExpenses > 0)
                        Text(tl('منها صرفيّات دفعها: {0}', ['$kCurrencyCode ${formatIQD(p.handExpenses)}']),
                            key: const ValueKey('emp-settle-hand-expenses'), style: AppType.micro(color: AppColors.textMid)),
                      const Divider(),
                    ],
                    if (_dueRow != null) _salaryDueBox(_dueRow!),
                    _line(tl('تفعيل نقديّ'), b('cash_activations').sum, b('cash_activations').count),
                    _line(tl('تسديد ديون'), b('debt_payments').sum, b('debt_payments').count),
                    _line(tl('بيع مواد نقداً'), b('sales_cash').sum, b('sales_cash').count),
                    const Divider(),
                    _line(p.openDebtApprox && p.openDebt != null ? tl('ديونه المفتوحة (تقريبيّة، لا تُصفَّر)') : tl('ديونه المفتوحة عند المشتركين (لا تُصفَّر)'),
                        p.openDebt, 0, strong: true, valueKey: const ValueKey('emp-settle-open-debt')),
                    if (p.openDebtUnavailable)
                      Text(tl('تعذّرت قراءة ديونه المفتوحة الآن — التسوية تشمل النقد وحده، والديون باقية عليه.'),
                          key: const ValueKey('emp-settle-open-debt-unavailable'), style: AppType.micro(color: AppColors.warning)),
                    _line(tl('ديونٌ أعطاها في الفترة'), p.debtOut, 0),
                    _line(tl('تفعيل بالآجل'), b('credit_activations').sum, b('credit_activations').count),
                    _line(tl('غير المدفوع من الجزئيّ'), b('partial_unpaid').sum, b('partial_unpaid').count),
                    _line(tl('ديون مضافة (ومنها بيعٌ بالآجل)'), b('debts_added').sum, b('debts_added').count),
                    const Divider(),
                    _line(tl('ربح الموظف ({0} عمليّة كاملة)', [p.opsCount]), p.profit, 0, strong: true),
                    Text(tl('الربح للعرض — لا يُطرح من النقد.'), style: AppType.micro(color: AppColors.textLow)),
                    if (p.holdsCount > 0) ...[
                      const SizedBox(height: Sp.sm),
                      Text(
                        tl('غير مؤكَّد (لا يدخل المبلغ): {0} عمليّة'
                        '{1}'
                        '{2} — نقدها يُصفَّر بالتسوية، ودينها يبقى حتى يُحرَّر.', [p.holdsCount, p.holdsCash > 0 ? tl(' · {0} نقداً', [formatIQD(p.holdsCash)]) : '', p.holdsDebt > 0 ? tl(' · {0} ديناً', [formatIQD(p.holdsDebt)]) : '']),
                        style: AppType.micro(color: AppColors.warning),
                      ),
                    ],
                    const SizedBox(height: Sp.md),
                    TextField(
                      controller: _note,
                      decoration: InputDecoration(hintText: tl('ملاحظة (اختياريّ)')),
                    ),
                  ],
                ),
    );
  }
}
