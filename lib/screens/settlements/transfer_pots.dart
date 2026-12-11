import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/transfer_pay_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_kit.dart';
import '../../services/employee_visibility.dart';
import 'transfer_list_sheet.dart';
import 'tw_cover_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «رصيد الحوالات» (٢٣ نوفمبر — المالك: «بعدها بالماستر مالته، الى ان المدير يسحبها يلا يعلم الحركة انه نزلت للكاش»): ما وصل
/// حوالةً لكلّ طريقة (زين كاش، ماستر، وأخرى باسمها) — خارج الصندوق حتى «سحب للصندوق». لا عمولة (المالك: «هو يصفرها من يمه»).
/// البيانات من GET /api/v2/transfer-pots ([TransferPayApi.pots])؛ السحب وإلغاؤه للمدير وحده ([TransferPotsData.canWithdraw]).
IconData transferViaIcon(String via) => switch (via) {
      'zaincash' => LucideIcons.smartphone300,
      'master' => LucideIcons.landmark300,
      _ => LucideIcons.arrowLeftRight300,
    };

/// بطاقة «رصيد الحوالات» — سطرٌ لكلّ طريقة بباقيها وزرّ «سحب للصندوق»، ومجموعها، و«آخر السحوبات» بإلغائها.
class TransferPotsCard extends StatefulWidget {
  const TransferPotsCard({super.key, required this.data, this.onWithdraw, this.onVoid, this.viewOnlyNote});

  final TransferPotsData data;
  final ValueChanged<TransferPotData>? onWithdraw;
  final ValueChanged<TransferWithdrawalData>? onVoid;

  /// «كل الشركات» (١١ ديسمبر): رصيد حوالات شركةٍ معروضة غير المفتوحة **للعرض** — لا سحب ولا إلغاء ولا «عرض الحوالات» ولا «لمن
  /// السحب» (كلّها نداءاتٌ لصفحتها وحدها)، وهذا سطر السبب مكانها. null = البطاقة كما كانت.
  final String? viewOnlyNote;

  @override
  State<TransferPotsCard> createState() => _TransferPotsCardState();
}

class _TransferPotsCardState extends State<TransferPotsCard> {
  bool _log = false;

  /// «لمن السحب» (٢٩ نوفمبر): غطاء السحوبات القائمة — يُطلب حين تُفتح «آخر السحوبات» وحدها، ومن جديد إن تغيّرت السحوبات.
  Map<int, TwCover> _covers = const {};
  String _coversFor = '';
  int _coversGen = 0;

  List<int> get _liveIds => [
        for (final w in widget.data.withdrawals)
          if (!w.isVoidRow && !w.voided) w.id,
      ];

  Future<void> _loadCovers() async {
    if (widget.viewOnlyNote != null) return; // للعرض: «لمن السحب» قراءةٌ لصفحة الشركة نفسها
    final ids = _liveIds;
    final key = ids.join(',');
    if (key == _coversFor) return;
    _coversFor = key;
    final gen = ++_coversGen;
    final c = ids.isEmpty ? const <int, TwCover>{} : (await TransferPayApi.covers(ids) ?? const <int, TwCover>{});
    if (!mounted || gen != _coversGen) return;
    setState(() => _covers = c);
  }

  @override
  void didUpdateWidget(TransferPotsCard old) {
    super.didUpdateWidget(old);
    if (_log && !identical(old.data, widget.data)) _loadCovers();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final d = widget.data;
    final pots = d.pots.where((p) => p.balance != 0 || p.received != 0 || p.withdrawn != 0).toList();
    const cur = kCurrencyCode;
    final withdrawals = d.withdrawals.where((w) => !w.isVoidRow).length;
    final viewOnly = widget.viewOnlyNote != null;
    return RpCard(
      key: const ValueKey('transfer-pots-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const RpIconBox(icon: LucideIcons.arrowLeftRight300, tone: RpTone.info, size: 36),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tl('رصيد الحوالات'), style: AppType.bodyBold(color: AppColors.textHi)),
                Text(tl('وصلتك حوالة — خارج الصندوق حتى تسحبها'), style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
          ]),
          const SizedBox(height: Sp.md),
          if (pots.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.sm),
              child: Text(tl('لا حوالات بعد — حين تستلم مبلغاً بزين كاش أو ماستر يظهر رصيده هنا.'),
                  key: const ValueKey('transfer-pots-empty'), style: AppType.muted(color: AppColors.textMid)),
            ),
          for (final p in pots) ...[
            _PotRow(
              pot: p,
              listable: !viewOnly,
              onWithdraw: viewOnly || !d.canWithdraw || widget.onWithdraw == null || p.balance <= 0 ? null : () => widget.onWithdraw!(p),
            ),
            if (p != pots.last) Divider(height: Sp.lg, color: AppColors.border),
          ],
          if (pots.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.md)),
              child: Row(children: [
                Expanded(
                  child: Text(tl('المجموع خارج الصندوق'),
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid)),
                ),
                Text('$cur ${formatIQD(d.total.round())}',
                    key: const ValueKey('transfer-pots-total'), style: AppType.bodyBold(color: AppColors.textHi)),
              ]),
            ),
          ],
          if (viewOnly) ...[
            const SizedBox(height: Sp.x6),
            Text(widget.viewOnlyNote!, key: const ValueKey('transfer-pots-routed-note'), style: AppType.micro(color: AppColors.textMid)),
          ] else if (!d.canWithdraw && pots.any((p) => p.balance > 0)) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('السحب للصندوق للمدير وحده.'),
                key: const ValueKey('transfer-pots-owner-only'), style: AppType.micro(color: AppColors.textMid)),
          ],
          if (d.withdrawals.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Divider(height: 1, color: AppColors.border),
            InkWell(
              key: const ValueKey('transfer-pots-log-toggle'),
              onTap: () {
                setState(() => _log = !_log);
                if (_log) _loadCovers();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Sp.sm),
                child: Row(children: [
                  Icon(LucideIcons.history300, size: 16, color: AppColors.textMid),
                  const SizedBox(width: Sp.x6),
                  Expanded(
                    child: Text(tl('آخر السحوبات ({0})', [withdrawals]), style: AppType.label(color: AppColors.textMid)),
                  ),
                  Icon(_log ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 16, color: AppColors.textLow),
                ]),
              ),
            ),
            if (_log)
              for (final w in d.withdrawals)
                _WithdrawalRow(
                  w: w,
                  cover: w.isVoidRow || w.voided ? null : _covers[w.id],
                  onVoid: !viewOnly && d.canWithdraw && widget.onVoid != null && !w.isVoidRow && !w.voided ? () => widget.onVoid!(w) : null,
                ),
          ],
        ],
      ),
    );
  }
}

class _PotRow extends StatelessWidget {
  const _PotRow({required this.pot, this.onWithdraw, this.listable = true});
  final TransferPotData pot;
  final VoidCallback? onWithdraw;

  /// «عرض الحوالات ومن حوّلها» — كشفٌ من صفحة الشركة نفسها: يُخفى في بطاقة العرض.
  final bool listable;

  @override
  Widget build(BuildContext context) {
    const cur = kCurrencyCode;
    return Row(key: ValueKey('transfer-pot-${pot.key}'), children: [
      Icon(transferViaIcon(pot.via), size: 20, color: AppColors.textMid),
      const SizedBox(width: Sp.sm),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(pot.label, style: AppType.bodyStrong(color: AppColors.textHi)),
          Text('$cur ${formatIQD(pot.balance.round())}',
              style: AppType.bodyBold(color: pot.balance < 0 ? AppColors.error : AppColors.brand)),
          if (pot.withdrawn != 0)
            // «وصل» و«· سُحب» قطعتان لا تنكسران — النقطة تنزل مع ما بعدها على الشاشة الضيّقة
            Wrap(children: [
              Text(tl('وصل {0} ', [formatIQD(pot.received.round())]), style: AppType.micro(color: AppColors.textLow)),
              Text(tl('· سُحب {0}', [formatIQD(pot.withdrawn.round())]), style: AppType.micro(color: AppColors.textLow)),
            ]),
          // «حوالات الطريقة» (٦ ديسمبر — «منو اللي يحوّل… بس مجموع كلّي طالع»): الطريقة ⇒ حوالاتها بأسمائها وحالها وتصديرها
          if (listable)
          InkWell(
            key: ValueKey('transfer-pot-list-${pot.key}'),
            onTap: () => showTransferListSheet(context, TwPotScope(key: pot.key, label: pot.label, via: pot.via)),
            borderRadius: BorderRadius.circular(R.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(LucideIcons.users300, size: 13, color: AppColors.info),
                const SizedBox(width: Sp.xs),
                Flexible(
                  child: Text(tl('عرض الحوالات ومن حوّلها'),
                      style: AppType.micro(color: AppColors.info).copyWith(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: Sp.xxs),
                Icon(tlChevronFwd, size: 13, color: AppColors.info),
              ]),
            ),
          ),
        ]),
      ),
      if (onWithdraw != null)
        OutlinedButton.icon(
          key: ValueKey('transfer-withdraw-${pot.key}'),
          onPressed: onWithdraw,
          icon: const Icon(LucideIcons.arrowDownToLine300, size: 16),
          label: Text(tl('سحب للصندوق')),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: Sp.md),
            textStyle: AppType.label(),
          ),
        ),
    ]);
  }
}

class _WithdrawalRow extends StatelessWidget {
  const _WithdrawalRow({required this.w, this.cover, this.onVoid});
  final TransferWithdrawalData w;

  /// «لمن السحب» (٢٩ نوفمبر): الحوالات التي غطّاها هذا السحب — أو null.
  final TwCover? cover;
  final VoidCallback? onVoid;

  @override
  Widget build(BuildContext context) {
    const cur = kCurrencyCode;
    final at = w.createdAt?.toLocal();
    final when = at == null ? '' : '${at.year}/${at.month.toString().padLeft(2, '0')}/${at.day.toString().padLeft(2, '0')} · ${clock12Ar(at)}';
    final amountColor = w.isVoidRow ? AppColors.error : (w.voided ? AppColors.textLow : AppColors.success);
    Widget row(Widget? coverToggle) => Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${w.isVoidRow ? 'إلغاء سحب من' : 'سحب من'} ${w.label}${w.voided ? ' · أُلغي' : ''}',
                style: AppType.body(color: AppColors.textHi)),
            if (when.isNotEmpty || w.note != null)
              Text([if (when.isNotEmpty) when, if (w.note != null) w.note!].join(' · '), style: AppType.micro(color: AppColors.textLow)),
            if (coverToggle != null) coverToggle,
          ]),
        ),
        const SizedBox(width: Sp.sm),
        Text('$cur ${formatIQD(w.amount.abs().round())}',
            style: AppType.bodyStrong(color: amountColor).copyWith(
              decoration: w.voided ? TextDecoration.lineThrough : null,
              decorationColor: AppColors.textLow,
            )),
        if (onVoid != null)
          IconButton(
            key: ValueKey('transfer-void-${w.id}'),
            tooltip: tl('إلغاء السحب'),
            onPressed: onVoid,
            visualDensity: VisualDensity.compact,
            icon: Icon(LucideIcons.undo2300, size: 18, color: AppColors.textMid),
          ),
      ]);
    return Padding(
      key: ValueKey('transfer-withdrawal-${w.id}'),
      padding: const EdgeInsets.symmetric(vertical: Sp.x6),
      // «لمن السحب»: السطر تحت التاريخ، والقائمة تحت الصفّ كلّه بعرضه
      child: cover == null ? row(null) : TwCoverHost(cover: cover!, builder: row, wid: w.id),
    );
  }
}

/// «سحب للصندوق» من رصيد طريقة — المبلغ الذي أنزله نقداً (بلا عمولة: الوكيل يصفّرها من عنده). true = سُحب (أو كان مسجَّلاً).
Future<bool?> showTransferWithdrawSheet(BuildContext context, TransferPotData pot) {
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    builder: (_) => _WithdrawSheet(pot: pot),
  );
}

class _WithdrawSheet extends StatefulWidget {
  const _WithdrawSheet({required this.pot});
  final TransferPotData pot;

  @override
  State<_WithdrawSheet> createState() => _WithdrawSheetState();
}

class _WithdrawSheetState extends State<_WithdrawSheet> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  late num _amount = widget.pot.balance > 0 ? widget.pot.balance.floor() : 0;
  bool _busy = false;

  /// مفتاح الطلب لهذا الشيت: الإعادة بعد انقطاعٍ تردّ السحب نفسه ولا تسحب مرّتين.
  final String _clientRef = TransferPayApi.newClientRef();

  @override
  void initState() {
    super.initState();
    if (_amount > 0) _amountCtrl.text = formatIQD(_amount.round());
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _setAmount(num v) {
    _amountCtrl.text = formatIQD(v.round());
    setState(() => _amount = v);
  }

  Future<void> _submit() async {
    final p = widget.pot;
    if (_busy || _amount <= 0 || _amount > p.balance) return;
    setState(() => _busy = true);
    final r = await TransferPayApi.withdraw(via: p.via, name: p.name, amount: _amount, note: _noteCtrl.text, clientRef: _clientRef);
    if (!mounted) return;
    setState(() => _busy = false);
    const cur = kCurrencyCode;
    if (r.ok) {
      // الإشعار قبل الإغلاق (على الطبقة العليا) فيبقى بعده
      showSheetSnack(context, r.duplicate ? tl('هذا السحب مسجَّلٌ من قبل — لم يُسحب مرّتين') : tl('سُحب {0} {1} من {2} إلى الصندوق', [cur, formatIQD(_amount.round()), p.label]));
      Navigator.of(context).pop(true);
      return;
    }
    if (r.unknown) {
      // قد يكون نُفّذ: الشيت يبقى بمفتاحه نفسه فالإعادة لا تسحب مرّتين
      showSheetSnack(context, tl('لم نتأكّد من السحب — حدّث رصيد الحوالات وتأكّد، والإعادة من هنا لا تسحب مرّتين'), isError: true);
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر السحب — لم يُنفَّذ شيء'), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = widget.pot;
    const cur = kCurrencyCode;
    final over = _amount > p.balance;
    final left = p.balance - _amount;
    final full = p.balance.floor();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.arrowDownToLine300,
        title: tl('سحب للصندوق'),
        subtitle: tl('من رصيد {0} — {1} {2}', [p.label, cur, formatIQD(p.balance.round())]),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: tl('المبلغ الذي سحبته نقداً'),
            gap: 9,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SheetBox(
                focused: _amount > 0,
                radius: 18,
                padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 14),
                child: AmountTextField(
                  key: const ValueKey('transfer-withdraw-amount'),
                  controller: _amountCtrl,
                  currency: cur,
                  onValue: (v) => setState(() => _amount = v),
                ),
              ),
              const SizedBox(height: 9),
              Wrap(spacing: 7, runSpacing: 7, children: [
                SheetQuickChip(
                  key: const ValueKey('transfer-withdraw-full'),
                  label: tl('كامل الرصيد'),
                  icon: LucideIcons.checkCheck300,
                  suggested: true,
                  selected: _amount == full,
                  onTap: () => _setAmount(full),
                ),
                for (final c in const [50000, 100000, 200000])
                  if (c < p.balance) SheetQuickChip(label: formatIQD(c), selected: _amount == c, onTap: () => _setAmount(c)),
              ]),
            ]),
          ),
          const SizedBox(height: Sp.lg),
          SheetBox(
            icon: LucideIcons.fileText300,
            child: TextField(
              key: const ValueKey('transfer-withdraw-note'),
              controller: _noteCtrl,
              style: AppType.input(),
              maxLength: 120,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: tl('ملاحظة (اختياري)'),
                hintStyle: AppType.input(color: AppColors.textPlaceholder),
              ),
            ),
          ),
          if (_amount > 0) ...[
            const SizedBox(height: Sp.lg),
            SheetResultBanner(
              icon: over ? LucideIcons.triangleAlert300 : LucideIcons.arrowLeft300,
              label: over ? tl('أكثر من رصيد {0}', [p.label]) : tl('يبقى برصيد {0}', [p.label]),
              value: over ? '$cur ${formatIQD(p.balance.round())} فقط' : '$cur ${formatIQD(left.round())}',
              tone: over ? AppTone.danger : AppTone.brand,
            ),
            const SizedBox(height: Sp.sm),
            Text(tl('يدخل الصندوق {0} {1} — ويظهر بـ«تسوية الحساب» سطر «سحب من {2}».', [cur, formatIQD(_amount.round()), p.label]),
                style: AppType.muted(color: AppColors.textMid)),
            if (!over) ...[
              const SizedBox(height: Sp.md),
              _WithdrawCovers(pot: p, amount: _amount),
            ],
          ],
        ],
      ),
      footer: SheetFooterBar(
        key: const ValueKey('transfer-withdraw-confirm'),
        label: _amount > 0 && !over ? tl('سحب {0} {1} للصندوق', [cur, formatIQD(_amount.round())]) : tl('سحب للصندوق'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _amount > 0 && !over && !_busy,
        onPressed: _submit,
      ),
    );
  }
}

/// «يغطّي هذا السحب» (٦ ديسمبر — «حوالات الطريقة»): حوالات من سيأكلها السحب قبل أن يُسجَّل — الأقدم أوّلاً كما يقابلها الخادم بعده
/// (FIFO لكلّ طريقة، «لمن السحب» نفسها). تعذّر القراءة ⇒ لا قسم (السحب نفسه لا يتوقّف عليه). كالموقع WithdrawCovers.
class _WithdrawCovers extends StatefulWidget {
  const _WithdrawCovers({required this.pot, required this.amount});
  final TransferPotData pot;
  final num amount;

  @override
  State<_WithdrawCovers> createState() => _WithdrawCoversState();
}

class _WithdrawCoversState extends State<_WithdrawCovers> {
  List<TwListItem>? _pending;
  bool _all = false;

  @override
  void initState() {
    super.initState();
    twListFetch(key: widget.pot.key).then((d) {
      if (!mounted || d == null) return;
      setState(() => _pending = twListPick(d.items, TwListTab.pending));
    });
  }

  @override
  Widget build(BuildContext context) {
    final pend = _pending;
    if (pend == null || widget.amount <= 0) return const SizedBox.shrink();
    const cur = kCurrencyCode;
    final take = <({TwListItem it, num x})>[];
    var left = widget.amount;
    for (final it in pend) {
      if (left <= 0.5) break;
      final x = it.pending < left ? it.pending : left;
      take.add((it: it, x: x));
      left -= x;
    }
    if (take.isEmpty) return const SizedBox.shrink();
    final shown = _all ? take : take.take(3).toList();
    final usernames = Sees.usernames;
    return Container(
      key: const ValueKey('transfer-withdraw-covers'),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.users300, size: 15, color: AppColors.textMid),
          const SizedBox(width: Sp.x6),
          Expanded(
            child: Text(tl('يغطّي هذا السحب — {0}', [twCountText(take.length)]), style: AppType.label(color: AppColors.textHi)),
          ),
        ]),
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 0.5, color: AppColors.divider),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.x6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: shown[i].it.nameFor(usernames: usernames), style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600)),
                  TextSpan(text: ' · \u2066${twDayTime(shown[i].it.atMs)}\u2069', style: AppType.micro(color: AppColors.textMid)),
                  if (shown[i].x + 0.5 < shown[i].it.amount)
                    TextSpan(
                        text: tl(' · جزءٌ\u00A0من\u00A0{0}', [formatIQD(shown[i].it.amount.round())]), style: AppType.micro(color: AppColors.textMid)),
                ])),
              ),
              const SizedBox(width: Sp.sm),
              Text('$cur ${formatIQD(shown[i].x.round())}', maxLines: 1, style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
        ],
        if (take.length > 3)
          InkWell(
            key: const ValueKey('transfer-withdraw-covers-all'),
            onTap: () => setState(() => _all = !_all),
            child: Padding(
              padding: const EdgeInsets.only(top: Sp.xxs),
              child: Text(_all ? tl('عرض أقلّ') : tl('و{0} غيرها — عرض الكلّ', [twCountText(take.length - 3)]),
                  style: AppType.micro(color: AppColors.info).copyWith(fontWeight: FontWeight.w600)),
            ),
          ),
      ]),
    );
  }
}

/// إلغاء سحب (مرّةً واحدة): يرجع المبلغ لرصيد طريقته ويخرج من الصندوق. true = أُلغي.
Future<bool?> showTransferVoidSheet(BuildContext context, TransferWithdrawalData w) async {
  const cur = kCurrencyCode;
  final ok = await showConfirmSheet(
    context,
    title: tl('إلغاء السحب'),
    message: tl('يرجع {0} {1} لرصيد «{2}» ويخرج من الصندوق. لا يُلغى السحب إلّا مرّةً واحدة.', [cur, formatIQD(w.amount.abs().round()), w.label]),
    confirmLabel: tl('تأكيد الإلغاء'),
    icon: LucideIcons.undo2300,
    tone: AppTone.danger,
  );
  if (ok != true || !context.mounted) return false;
  final r = await TransferPayApi.voidWithdrawal(w.id);
  if (!context.mounted) return r.ok;
  if (r.ok) {
    showSheetSnack(context, r.duplicate ? tl('هذا السحب ملغى من قبل') : tl('أُلغي السحب — رجع {0} {1} لرصيد {2}', [cur, formatIQD(w.amount.abs().round()), w.label]));
  } else if (r.unknown) {
    showSheetSnack(context, tl('لم نتأكّد من الإلغاء — حدّث رصيد الحوالات وتأكّد قبل أن تعيده'), isError: true);
  } else {
    showSheetSnack(context, r.message ?? tl('تعذّر الإلغاء — لم يُنفَّذ شيء'), isError: true);
  }
  return r.ok || r.unknown;
}
