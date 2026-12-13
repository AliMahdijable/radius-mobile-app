import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/employee_ledger_api.dart';
import '../../api/employee_limits_api.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/money_text.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «حساب الموظّف بكلّ شركاته» (١١ ديسمبر — وكيلٌ: «مفعّل بشركتين بس ما يظهر حركاته»، ثمّ المالك: «ابدي» على «نفس الشاشة تعرض
/// الشركتين: أرقام كلّ شركة ومجموعها، والحدود تبقى لكلّ شركة بروحها، و«تسوية مع الموظف» تسوّي الشركتين بضغطة، والسلف والقروض
/// من الشركتين»).
///
/// موظّفٌ بأكثر من صفحة (server/employeeLinks.js) له بكلّ صفحةٍ صفٌّ بحدوده وفترته وتسويته وحسابه. الشاشة تقرأ صفّه في كلّ شركةٍ
/// أخرى من «شركاتي» بطريق «كل الشركات» — موجَّهٌ صراحةً بمفتاحها (الخادم يتحقّق أنّ الحساب يملكها وأنّ الصفّ من موظّفيها، وتسويتها
/// خلف employee_limits_routed). للمالك وحده، والمفتوحة كما كانت حرفاً.
class PersonCompany {
  const PersonCompany({
    required this.name,
    required this.isOpen,
    this.key,
    required this.employeeId,
    this.status,
    this.reason,
    this.account,
  });

  final String name;

  /// الشركة المفتوحة (صفّ الشاشة نفسه) — نداءاتها كما كانت، بلا مفتاح.
  final bool isOpen;

  /// مفتاح «كل الشركات» لغير المفتوحة (null لها، ولصفحةٍ ليست في «شركاتي»).
  final String? key;
  final int employeeId;
  final EmployeeLimitStatus? status;

  /// لماذا لا أرقام لها (تحتاج دخولاً، غير متاحة، تعذّرت القراءة، ليست في الحساب) — تُسمّى ولا تُعدّ صفراً.
  final String? reason;

  /// حسابه «له / عليه» فيها (إن كانت حركات الموظف مفتوحةً لتلك الصفحة وقُرئ).
  final LedgerAccount? account;

  /// أرقام فترةٍ قائمة مقروءة ⇒ تدخل المجموع.
  bool get counts => status != null && status!.started && !status!.statusUnavailable;

  /// لم تُضبط حدوده فيها (لا فترة) — ليس تعذّراً ولا يُسمّى في «لا يدخل المجموع».
  bool get notStarted => status != null && !status!.started;

  /// تُسوّى من هذه الشاشة: فترةٌ قائمة — المفتوحة دائماً، وغيرها حين يقبل الخادم تسويتها موجَّهةً (`routed_writes`).
  bool get settleable => status != null && status!.started && (isOpen || status!.routedWrites == true);
}

class EmployeePerson {
  EmployeePerson._();

  /// شركات الموظّف كلّها (المفتوحة أوّلاً) — null حين لا صفحات أخرى له، أو ليست جلسة مالك، أو «كل الشركات» مطفأ للحساب.
  /// لا يرمي: ما تعذّر من شركةٍ يحمل سببه ([PersonCompany.reason]).
  static Future<List<PersonCompany>?> load(EmployeeLimitStatus open, {LedgerAccount? openAccount, bool withLedger = false}) async {
    if (open.pages.length < 2 || !MergedMode.ownerSession) return null;
    final MergedCompaniesData data;
    try {
      data = await MergedMode.load();
    } catch (_) {
      return null;
    }
    if (!data.routing) return null;
    EmployeePersonPage? cur;
    final others = <EmployeePersonPage>[];
    for (final p in open.pages) {
      if (p.current) {
        cur = p;
      } else {
        others.add(p);
      }
    }
    if (others.isEmpty) return null;
    final openName = companyFor(cur?.pageId)?.name ?? cur?.pageName ?? tl('الشركة المفتوحة');
    final rest = await Future.wait(others.map((p) => _one(p, withLedger: withLedger)));
    return [
      PersonCompany(name: openName, isOpen: true, employeeId: open.employeeId, status: open, account: openAccount),
      ...rest,
    ];
  }

  /// شركة الحساب التي معرّف مديرها [adminId] (صيغة `pages[].page_id` نفسها).
  static MergedCompany? companyFor(String? adminId) {
    if (adminId == null) return null;
    for (final c in MergedMode.companies) {
      if (c.adminId == adminId) return c;
    }
    return null;
  }

  static Future<PersonCompany> _one(EmployeePersonPage p, {required bool withLedger}) async {
    final c = companyFor(p.pageId);
    final name = c?.name ?? p.pageName ?? p.pageId;
    if (c == null || !CompanyRoute.keyRe.hasMatch(c.key)) {
      return PersonCompany(name: name, isOpen: false, employeeId: p.employeeId, reason: tl('ليست ضمن «شركاتي» في هذا الحساب.'));
    }
    if (!c.usable) {
      return PersonCompany(
        name: name,
        isOpen: false,
        key: c.key,
        employeeId: p.employeeId,
        reason: c.status == MergedStatus.needsLogin
            ? tl('تحتاج دخولاً من «شركاتي» لتُقرأ هنا.')
            : tl('غير متاحةٍ الآن — حاول بعد قليل.'),
      );
    }
    final results = await Future.wait<Object?>([
      EmployeeLimitsApi.get(p.employeeId, companyKey: c.key),
      withLedger ? EmployeeLedgerApi.account(p.employeeId, companyKey: c.key) : Future<Object?>.value(null),
    ]);
    final r = results[0] as LimitsResult<EmployeeLimitStatus>;
    final l = results[1] as LedgerResult<LedgerAccount>?;
    return PersonCompany(
      name: name,
      isOpen: false,
      key: c.key,
      employeeId: p.employeeId,
      status: r.data,
      reason: r.data == null ? (r.message ?? tl('تعذّرت القراءة الآن — حاول بعد قليل.')) : null,
      account: l?.data,
    );
  }
}

String _iqd(double v) => '$kCurrencyCode ${formatIQD(v)}';

/// سطر «اسم — قيمة»: الاسم يلتفّ لسطرين، والقيمة تصغر ولا تُقصّ (٣٢٠ بكسلاً × ١٫٢).
class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.valueKey, this.strong = false, this.money = true});
  final String label;
  final String value;
  final Key? valueKey;
  final bool strong;
  final bool money;

  @override
  Widget build(BuildContext context) {
    final vs = strong ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textHi);
    // القيمة بعرضها الطبيعيّ عند الحافّة (حتى ٦٠٪ من السطر — أكبر منه يصغر ولا يُقصّ)، والاسم يأخذ الباقي
    return LayoutBuilder(
      builder: (context, box) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid)),
            ),
            const SizedBox(width: Sp.sm),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth.isFinite ? box.maxWidth * 0.6 : 240),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerEnd,
                child: money ? moneyText(value, key: valueKey, style: vs, maxLines: 1) : Text(value, key: valueKey, maxLines: 1, style: vs),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpenTag extends StatelessWidget {
  const _OpenTag();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
        decoration: BoxDecoration(color: AppColors.brand.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(R.md)),
        child: Text(tl('المفتوحة'), maxLines: 1, style: AppType.micro(color: AppColors.brand)),
      );
}

/// «نفّذ هنا منذ ربطه 3 عمليّات خارج العدّ: تفعيل 2 · تسديد 1.» (١٣ ديسمبر) — null حين لا شيء.
String? preCountLine(EmployeePreCount? p) {
  if (p == null || p.total <= 0) return null;
  final parts = <String>[
    if (p.activations > 0) '${tl('تفعيل')} ${p.activations}',
    if (p.extensions > 0) '${tl('تمديد')} ${p.extensions}',
    if (p.debtPayments > 0) '${tl('تسديد')} ${p.debtPayments}',
    if (p.debtsAdded > 0) '${tl('إضافة دين أو رصيد')} ${p.debtsAdded}',
  ];
  final n = arCount(p.total, one: tl('عمليّة'), two: tl('عمليّتين'), few: tl('عمليّات'), many: tl('عمليّةً'));
  return tl('نفّذ هنا منذ ربطه {0} خارج العدّ: {1}.', [n, parts.join(' · ')]);
}

/// «حسب الشركة»: أرقام فترته في كلّ شركة ومجموعها — المفتوحة أوّلاً. ما تعذّر يُسمّى ولا يدخل المجموع (لا صفر مكانه).
/// [onStartCount] (١٣ ديسمبر — «ابدأ العدّ هنا»): زرٌّ لكلّ شركةٍ لم يبدأ عدّه فيها ويُقبل بدؤه من هنا (المفتوحة، أو غيرها حين يقبل
/// الخادم كتابتها موجَّهةً `routed_writes`)؛ null ⇒ بلا زرّ (جارٍ بدءٌ آخر، أو المستدعي لا يبدأ).
class EmployeePersonCard extends StatelessWidget {
  const EmployeePersonCard({super.key, required this.companies, this.onStartCount});
  final List<PersonCompany> companies;
  final void Function(PersonCompany c)? onStartCount;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final counted = companies.where((c) => c.counts).toList();
    final left = companies.where((c) => !c.counts && !c.notStarted).map((c) => '«${c.name}»').toList();
    double sum(double Function(EmployeeLimitStatus s) f) => counted.fold(0.0, (a, c) => a + f(c.status!));
    final ops = counted.fold<int>(0, (a, c) => a + c.status!.opsCount);
    return Container(
      key: const ValueKey('emp-person-card'),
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
            children: [
              Icon(LucideIcons.building2300, size: 16, color: AppColors.brand),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(tl('حسب الشركة'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
              ),
            ],
          ),
          for (var i = 0; i < companies.length; i++) ...[
            Divider(height: Sp.xl, thickness: 1, color: AppColors.border),
            _CompanyBlock(c: companies[i], index: i, onStart: onStartCount),
          ],
          Divider(height: Sp.xl, thickness: 1, color: AppColors.border),
          Text(tl('المجموع'), key: const ValueKey('emp-person-total'), style: AppType.bodyBold(color: AppColors.textHi)),
          const SizedBox(height: 2),
          _Line(label: tl('الإيرادات النقديّة'), value: _iqd(sum((s) => s.cashIn)), valueKey: const ValueKey('emp-person-total-cash'), strong: true),
          _Line(label: tl('ديونه المفتوحة عند المشتركين'), value: _iqd(sum((s) => s.openDebt)), valueKey: const ValueKey('emp-person-total-debt'), strong: true),
          _Line(label: tl('عمليّات كاملة'), value: '$ops', valueKey: const ValueKey('emp-person-total-ops'), strong: true, money: false),
          if (left.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text(tl('لا يدخل المجموع: {0} — لم تُقرأ أرقامها.', [left.join('، ')]),
                  key: const ValueKey('emp-person-total-left'), style: AppType.micro(color: AppColors.warning)),
            ),
        ],
      ),
    );
  }
}

class _CompanyBlock extends StatelessWidget {
  const _CompanyBlock({required this.c, required this.index, this.onStart});
  final PersonCompany c;
  final int index;
  final void Function(PersonCompany c)? onStart;

  @override
  Widget build(BuildContext context) {
    final s = c.status;
    // «ابدأ العدّ هنا» (١٣ ديسمبر): لم يبدأ العدّ ويُقبل بدؤه من هنا (المفتوحة، أو الموجَّهة المقبولة)
    final canStart = c.notStarted && onStart != null && (c.isOpen || s?.routedWrites == true);
    final String? note = c.counts
        ? null
        : c.notStarted
            ? (canStart
                ? (c.isOpen ? tl('لم يبدأ العدّ هنا بعد.') : tl('لم يبدأ العدّ في هذه الشركة بعد.'))
                : (c.isOpen ? tl('لم تُضبط حدوده هنا بعد.') : tl('لم تُضبط حدوده في هذه الشركة — اضبطها من صفحتها.')))
            : (s != null && s.statusUnavailable)
                ? (s.note ?? tl('تعذّرت قراءة حاله الآن — حاول بعد قليل.'))
                : (c.reason ?? tl('تعذّرت القراءة الآن — حاول بعد قليل.'));
    final warn = !c.counts && !c.notStarted;
    final pre = c.notStarted ? preCountLine(s?.preCount) : null;
    return Column(
      key: ValueKey('emp-person-co-$index'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
            ),
            if (c.isOpen) ...[const SizedBox(width: Sp.sm), const _OpenTag()],
          ],
        ),
        const SizedBox(height: 2),
        if (note != null) ...[
          Text(note, key: ValueKey('emp-person-co-$index-note'), style: AppType.micro(color: warn ? AppColors.warning : AppColors.textLow)),
          if (pre != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(pre, key: ValueKey('emp-person-co-$index-pre'), style: AppType.micro(color: AppColors.textMid)),
            ),
          if (canStart)
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  key: ValueKey('emp-person-co-$index-start'),
                  onPressed: () => onStart!(c),
                  icon: Icon(LucideIcons.play300, size: 16, color: AppColors.brand),
                  label: Text(tl('ابدأ العدّ هنا'), maxLines: 1, style: AppType.labelBold(color: AppColors.brand)),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: Sp.md),
                    side: BorderSide(color: AppColors.brand.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                  ),
                ),
              ),
            ),
        ] else ...[
          _Line(label: tl('الإيرادات النقديّة'), value: _iqd(s!.cashIn), valueKey: ValueKey('emp-person-co-$index-cash')),
          _Line(label: tl('ديونه المفتوحة عند المشتركين'), value: _iqd(s.openDebt), valueKey: ValueKey('emp-person-co-$index-debt')),
          _Line(label: tl('عمليّات كاملة'), value: '${s.opsCount}', valueKey: ValueKey('emp-person-co-$index-ops'), money: false),
        ],
      ],
    );
  }
}

// ─────────────────────────── «تسوية مع الموظف — كلّ الشركات» ───────────────────────────

/// شيت تسويته في كلّ شركةٍ تُسوّى من هنا ([PersonCompany.settleable]) بضغطةٍ واحدة: معاينةٌ طازجة لكلّ شركة ← تأكيدٌ واحد يسوّي
/// كلّاً بحدّه وأرقامه ومفتاح تكراره (واحدةً بعد واحدة). يُرجع true حين سُوّيت واحدةٌ على الأقلّ.
Future<bool?> showEmployeePersonSettleSheet(BuildContext context, {required String name, required List<PersonCompany> companies}) {
  return showAppSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => EmployeePersonSettleSheet(name: name, companies: companies),
  );
}

enum _Out { pending, done, retry, refused }

class _Item {
  _Item(this.c);
  final PersonCompany c;
  SettlementPreview? p;
  String? error;
  String key = _newKey();
  _Out out = _Out.pending;
  String? outText;

  static int _seq = 0;
  static String _newKey() => 'ep${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';

  /// يُرسل بالتأكيد التالي: له معاينة ولم يُسوَّ ولم يُرفض.
  bool get ready => p != null && out != _Out.done && out != _Out.refused;
}

class EmployeePersonSettleSheet extends StatefulWidget {
  const EmployeePersonSettleSheet({super.key, required this.name, required this.companies});
  final String name;
  final List<PersonCompany> companies;
  @override
  State<EmployeePersonSettleSheet> createState() => _EmployeePersonSettleSheetState();
}

class _EmployeePersonSettleSheetState extends State<EmployeePersonSettleSheet> {
  late final List<_Item> _items = widget.companies.where((c) => c.settleable).map(_Item.new).toList();
  late final List<PersonCompany> _off = widget.companies.where((c) => !c.settleable).toList();
  final _note = TextEditingController();
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _preview(_items);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _preview(Iterable<_Item> which) async {
    final list = which.toList();
    setState(() => _loading = true);
    await Future.wait(list.map((it) async {
      final r = await EmployeeLimitsApi.preview(it.c.employeeId, companyKey: it.c.isOpen ? null : it.c.key);
      it.p = r.data;
      it.error = r.data == null ? (r.message ?? tl('تعذّرت المعاينة')) : null;
      it.key = _Item._newKey();
      it.out = _Out.pending;
      it.outText = null;
    }));
    if (mounted) setState(() => _loading = false);
  }

  /// لم يتأكّد هل وصل (لا ردّ، أو جلسة الشركة/خادمها لم يُجب): يُعاد بالمعاينة والمفتاح نفسيهما ⇒ لا تسويتان.
  static bool _unsure(LimitsResult<EmployeeSettlement> r) {
    if (r.status == null && r.code == null) return true;
    if ((r.status ?? 0) >= 500) return true;
    return const {CompanyRouteCodes.sessionExpired, CompanyRouteCodes.upstream, CompanyRouteCodes.echo}.contains(r.code);
  }

  Future<void> _confirm() async {
    final todo = _items.where((i) => i.ready).toList();
    if (todo.isEmpty || _busy) return;
    setState(() => _busy = true);
    final stale = <_Item>[];
    for (final it in todo) {
      final r = await EmployeeLimitsApi.settle(it.c.employeeId, it.p!,
          note: _note.text, idempotencyKey: it.key, companyKey: it.c.isOpen ? null : it.c.key);
      if (r.ok) {
        it.out = _Out.done;
        it.outText = null;
      } else if (r.code == 'STALE' || r.code == 'HEAD_CHANGED') {
        stale.add(it);
      } else if (_unsure(r)) {
        it.out = _Out.retry;
        it.outText = tl('لم يتأكّد إتمام التسوية — أكّد من جديد (لا تتكرّر التسوية).');
      } else {
        it.out = _Out.refused;
        it.outText = r.message ?? tl('تعذّرت التسوية');
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (_items.every((i) => i.out == _Out.done)) {
      Navigator.of(context).pop(true);
      return;
    }
    if (stale.isNotEmpty) {
      await _preview(stale);
      if (!mounted) return;
      for (final it in stale) {
        it.outText = tl('تغيّرت الأرقام — راجعها ثمّ أكّد.');
      }
      setState(() {});
    }
  }

  String _offReason(PersonCompany c) {
    if (c.notStarted) return tl('لم تُضبط حدوده فيها — لا تسوية لها.');
    if (c.status != null && c.status!.started) return tl('تسويتها من صفحتها الآن.');
    return c.reason ?? tl('تعذّرت القراءة الآن — حاول بعد قليل.');
  }

  Widget _block(_Item it, int i) {
    final p = it.p;
    final done = it.out == _Out.done;
    return Container(
      key: ValueKey('emp-person-settle-$i'),
      margin: const EdgeInsets.only(bottom: Sp.sm),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: done ? AppColors.successSoftBg : AppColors.bg,
        borderRadius: BorderRadius.circular(R.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(it.c.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi))),
              if (done) ...[
                const SizedBox(width: Sp.sm),
                Text(tl('تمّت التسوية'), key: ValueKey('emp-person-settle-$i-done'), style: AppType.bodyBold(color: AppColors.success)),
              ],
            ],
          ),
          if (p == null)
            Text(it.error ?? tl('تعذّرت المعاينة'), style: AppType.micro(color: AppColors.error))
          else ...[
            _Line(label: tl('النقد الذي يسلّمه الموظف'), value: _iqd(p.toHandOver ?? p.cashIn), valueKey: ValueKey('emp-person-settle-$i-cash'), strong: true),
            _Line(
              label: tl('ديونه المفتوحة عند المشتركين (لا تُصفَّر)'),
              value: p.openDebt == null ? '—' : _iqd(p.openDebt!),
              valueKey: ValueKey('emp-person-settle-$i-debt'),
            ),
            _Line(label: tl('عمليّات كاملة'), value: '${p.opsCount}', money: false),
          ],
          if (it.outText != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(it.outText!,
                  key: ValueKey('emp-person-settle-$i-out'),
                  style: AppType.micro(color: it.out == _Out.refused ? AppColors.error : AppColors.warning)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _items.where((i) => i.ready).toList();
    final total = ready.fold<double>(0, (a, i) => a + (i.p!.toHandOver ?? i.p!.cashIn));
    final anyDone = _items.any((i) => i.out == _Out.done);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.handCoins300,
        title: tl('تسوية مع الموظف — كلّ الشركات'),
        subtitle: widget.name,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(anyDone),
      ),
      footer: _loading
          ? null
          : SheetFooterBar(
              label: _busy
                  ? tl('جارٍ التسوية...')
                  : ready.isEmpty
                      ? tl('تمّ')
                      : tl('تأكيد التسوية — تصفير النقد'),
              icon: ready.isEmpty ? LucideIcons.x300 : LucideIcons.check300,
              busy: _busy,
              onPressed: ready.isEmpty ? () => Navigator.of(context).pop(anyDone) : _confirm,
            ),
      body: _loading
          ? const Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator()))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (ready.isNotEmpty) ...[
                  Text(tl('المجموع الذي يسلّمه'), style: AppType.micro(color: AppColors.textLow)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: moneyText(_iqd(total), key: const ValueKey('emp-person-settle-total'), style: AppType.amount(color: AppColors.textHi)),
                  ),
                  const SizedBox(height: Sp.md),
                ],
                for (var i = 0; i < _items.length; i++) _block(_items[i], i),
                for (final c in _off)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.sm),
                    child: Text(tl('«{0}»: {1}', [c.name, _offReason(c)]), style: AppType.micro(color: AppColors.textMid)),
                  ),
                Text(tl('تسوية كلّ شركةٍ بأرقامها، وديونه المفتوحة باقيةٌ عليه.'), style: AppType.micro(color: AppColors.textLow)),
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
