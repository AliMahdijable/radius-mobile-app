import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/balance_requests_api.dart';
import '../../api/dashboard_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/format.dart';
import '../../core/util/phone.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import '../tickets/ticket_image.dart';
import 'balance_request_widgets.dart';
import '../../services/pay_qr.dart' show PayQr;
import '../../widgets/pay_qr_tile.dart';
import '../../core/widgets/money_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «طلباتك»: آخر عشرة (المالك ٢٤ نوفمبر: «الطلبات اخر ١٠ قرات») — الخادم يعيد عشرين.
const kBalanceReqSubList = 10;

/// «طلب رصيد من مديرك» — قسم المدير الفرعيّ (المالك ٢٣ نوفمبر: «النظام يكشف المدراء الفرعيين، اللي فوقهم مدير عندنا مسجل… يسوي
/// طلب رصيد من المدير الاعلى… يدز له صورة حوالة… نحط بيها الماستر كارد مالته والتواصل مالته»). رصيده، ومديره (واتساب/اتصال)،
/// و«ادفع لمديرك» (بيانات بوّابة المشترك عنده)، وطلباته بحالها — والطلب: المبلغ + «كيف دفعت؟» + صورة الحوالة.
class SubBalanceRequestScreen extends StatefulWidget {
  const SubBalanceRequestScreen({super.key, this.wallet = DashboardApi.fetchWallet, this.pickImage = pickTicketImage});

  /// رصيد الصفحة بالساس (admin-widgets) — قابلٌ للحقن في الاختبار.
  final Future<WalletResult?> Function() wallet;
  final TicketImagePicker pickImage;

  @override
  State<SubBalanceRequestScreen> createState() => _SubBalanceRequestScreenState();
}

class _SubBalanceRequestScreenState extends State<SubBalanceRequestScreen> {
  num? _balance;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await Future.wait([
      BalanceReqState.refreshMe(force: true),
      widget.wallet().then((w) {
        if (mounted && w != null) setState(() => _balance = w.balance);
      }).catchError((_) {}),
    ]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _request(BalanceReqMe me) async {
    final ok = await showBalanceRequestSheet(context, me, pickImage: widget.pickImage);
    if (ok == true && mounted) {
      unawaited(showSheetSnack(context, tl('وصل طلبك لمديرك — يوصلك إشعار بردّه'), isError: false));
      await BalanceReqState.refreshMe(force: true);
    }
  }

  Future<void> _cancel(BalanceRequest r) async {
    final yes = await showConfirmSheet(
      context,
      title: tl('إلغاء الطلب؟'),
      message: tl('طلب {0} — يُحذف من قائمة مديرك', [balanceReqIqd(r.amount)]),
      confirmLabel: tl('إلغاء الطلب'),
      tone: AppTone.danger,
      icon: LucideIcons.x300,
    );
    if (yes != true || !mounted) return;
    final res = await BalanceRequestsApi.cancel(r.id);
    if (!mounted) return;
    if (!res.ok) {
      unawaited(showSheetSnack(context, res.message ?? tl('تعذّر الإلغاء'), isError: true));
    }
    await BalanceReqState.refreshMe(force: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(tl('طلب رصيد من مديرك'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: tl('طلب رصيد من مديرك'),
      ),
      body: ValueListenableBuilder<BalanceReqMe>(
        valueListenable: BalanceReqState.me,
        builder: (context, me, _) {
          if (_loading && !me.enabled) return const Center(child: CircularProgressIndicator());
          if (!me.enabled) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(Sp.xl),
                child: Text(tl('«طلب رصيد من مديرك» غير متاح لحسابك'),
                    textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
              ),
            );
          }
          final parent = me.parent!;
          final open = me.requests.where((r) => r.isOpen).toList();
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              key: const ValueKey('balreq-sub-list'),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
              children: [
                _Hero(balance: _balance, me: me),
                const SizedBox(height: Sp.md),
                FilledButton.icon(
                  key: const ValueKey('balreq-new'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.brand,
                    disabledBackgroundColor: AppColors.surfaceDisabled,
                    minimumSize: const Size.fromHeight(H.button),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                  ),
                  onPressed: me.canRequest && open.isEmpty ? () => _request(me) : null,
                  icon: Icon(LucideIcons.handCoins300, size: 20, color: me.canRequest && open.isEmpty ? AppColors.onBrand : AppColors.textLow),
                  label: Text(open.isEmpty ? tl('طلب رصيد') : tl('عندك طلب بانتظار مديرك'),
                      style: AppType.button(color: me.canRequest && open.isEmpty ? AppColors.onBrand : AppColors.textLow)),
                ),
                if (!me.canRequest) ...[
                  const SizedBox(height: Sp.sm),
                  BalanceReqHint(icon: LucideIcons.lock300, text: tl('طلب الرصيد لمدير الصفحة وحده')),
                ],
                const SizedBox(height: Sp.lg),
                _SectionLabel(tl('مديرك')),
                _ParentCard(parent: parent),
                if (me.pay.any) ...[
                  const SizedBox(height: Sp.lg),
                  _SectionLabel(tl('ادفع لمديرك'), trailing: tl('اضغط الرقم للنسخ')),
                  _PayCard(pay: me.pay, owner: parent.title),
                  const SizedBox(height: Sp.sm),
                  BalanceReqHint(
                    icon: LucideIcons.info300,
                    text: tl('حوّل وأرسل صورة الحوالة مع الطلب — أو اطلب «كاش» وسلّمه باليد، أو «آجل» يصير ديناً عليك'),
                  ),
                ],
                const SizedBox(height: Sp.lg),
                _SectionLabel(tl('طلباتك')),
                if (me.requests.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Sp.lg),
                    child: Text(tl('لا طلبات بعد'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textLow)),
                  )
                else
                  // آخر عشرة وحدها — والنقر يفتح تفاصيله (المالك: «من ينقر عليه يظهر تاريخ الحركة وملخّص الحركة»)
                  for (final r in me.requests.take(kBalanceReqSubList)) ...[
                    _MyRequestCard(
                      request: r,
                      parent: parent,
                      onCancel: r.isPending ? () => _cancel(r) : null,
                      onTap: () => showMyBalanceRequestDetails(context, r, parent),
                    ),
                    const SizedBox(height: Sp.sm),
                  ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.sm, right: Sp.xs, left: Sp.xs),
        child: Row(children: [
          Expanded(child: Text(text, maxLines: 2, style: AppType.label(color: AppColors.textMid))),
          if (trailing != null) Text(trailing!, maxLines: 1, style: AppType.muted()),
        ]),
      );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.balance, required this.me});
  final num? balance;
  final BalanceReqMe me;

  @override
  Widget build(BuildContext context) {
    final last = me.lastDepositAt;
    return Container(
      key: const ValueKey('balreq-hero'),
      padding: const EdgeInsets.all(Sp.xl),
      decoration: BoxDecoration(color: AppColors.brandSurface, borderRadius: BorderRadius.circular(R.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(LucideIcons.wallet300, size: 18, color: AppColors.onBrandSecondary),
          const SizedBox(width: Sp.sm),
          Text(tl('رصيدك بالساس'), style: AppType.label(color: AppColors.onBrandSecondary)),
        ]),
        const SizedBox(height: Sp.sm),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: moneyText(balance == null ? '—' : balanceReqIqdSigned(balance!),
              style: AppType.amount(color: AppColors.onBrand).copyWith(fontSize: 30)),
        ),
        const SizedBox(height: Sp.md),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          if (last != null)
            _HeroChip(
              icon: LucideIcons.history300,
              text: tl('آخر شحن {0}{1}', [balanceReqWhen(last), me.lastDepositLoan ? tl(' (آجل)') : '']),
            ),
          if (me.pending > 0) _HeroChip(icon: LucideIcons.hourglass300, text: tl('طلبٌ بانتظار مديرك')),
        ]),
      ]),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xs + 2),
        decoration: BoxDecoration(color: AppColors.onBrand.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(R.pill)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: AppColors.onBrand),
          const SizedBox(width: Sp.xs),
          Flexible(child: Text(text, maxLines: 2, style: AppType.label(color: AppColors.onBrand))),
        ]),
      );
}

class _ParentCard extends StatelessWidget {
  const _ParentCard({required this.parent});
  final BalanceReqParent parent;

  Future<void> _open(BuildContext context, Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && context.mounted) unawaited(showSheetSnack(context, tl('تعذّر فتح التطبيق'), isError: true));
  }

  @override
  Widget build(BuildContext context) {
    final wa = parent.whatsapp ?? parent.phone;
    final tel = parent.phone ?? parent.whatsapp;
    final initial = parent.title.characters.isEmpty ? tl('؟') : parent.title.characters.first;
    return BalanceReqCard(
      child: Row(children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: AppTone.brand.softBg,
          child: Text(initial, style: AppType.title(color: AppTone.brand.fill)),
        ),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(parent.title, maxLines: 2, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
            if (parent.username != null)
              Text(parent.username!, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr,
                  style: AppType.muted()),
          ]),
        ),
        if (wa != null)
          _RoundAction(
            key: const ValueKey('balreq-parent-wa'),
            icon: ChannelIcons.whatsapp,
            label: tl('واتساب'),
            tone: AppTone.whatsapp,
            onTap: () => _open(context, Uri.parse('https://wa.me/${waPhone(wa)}')),
          ),
        if (tel != null) ...[
          const SizedBox(width: Sp.sm),
          _RoundAction(
            key: const ValueKey('balreq-parent-call'),
            icon: LucideIcons.phone300,
            label: tl('اتصال'),
            tone: AppTone.brand,
            onTap: () => _open(context, Uri(scheme: 'tel', path: tel.replaceAll(RegExp(r'[^0-9+]'), ''))),
          ),
        ],
      ]),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({super.key, required this.icon, required this.label, required this.tone, required this.onTap});
  final IconData icon;
  final String label;
  final AppTone tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(R.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Sp.xs),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(radius: 20, backgroundColor: tone.softBg, child: Icon(icon, size: 18, color: tone.fill)),
            const SizedBox(height: 4),
            Text(label, style: AppType.muted()),
          ]),
        ),
      );
}

class _PayCard extends StatelessWidget {
  const _PayCard({required this.pay, required this.owner});
  final BalanceReqPay pay;
  final String owner;

  @override
  Widget build(BuildContext context) {
    // «باركود الدفع» (٢٥ نوفمبر): كلّ طريقةٍ برقمها أو باركودها أو كليهما كما اختار مديرك
    final rows = <Widget>[
      if (pay.zaincash != null || pay.zaincashQr != null)
        _PayWay(id: 'balreq-pay-zaincash', icon: LucideIcons.smartphone300, title: tl('زين كاش'), value: pay.zaincash, qr: pay.zaincashQr, owner: owner),
      if (pay.master != null || pay.masterQr != null)
        _PayWay(id: 'balreq-pay-master', icon: LucideIcons.creditCard300, title: tl('ماستر كارد'), value: pay.master, qr: pay.masterQr, owner: owner),
    ];
    return BalanceReqCard(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm),
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, color: AppColors.border),
          rows[i],
        ],
        if (pay.note != null) ...[
          Divider(height: 1, color: AppColors.border),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.sm),
            child: BalanceReqHint(icon: LucideIcons.stickyNote300, text: pay.note!),
          ),
        ],
      ]),
    );
  }
}

/// «باركود الدفع» (٢٥ نوفمبر): الطريقة كما اختار مديرك — الرقم، أو الرقم والباركود، أو الباركود وحده؛ وتعذّر تحميل الصورة ⇒ الرقم
/// احتياطاً (لا يبقى بلا طريقٍ للدفع).
class _PayWay extends StatefulWidget {
  const _PayWay({required this.id, required this.icon, required this.title, required this.value, required this.qr, required this.owner});
  final String id;
  final IconData icon;
  final String title;
  final String? value;
  final PayQr? qr;
  final String owner;

  @override
  State<_PayWay> createState() => _PayWayState();
}

class _PayWayState extends State<_PayWay> {
  bool _broken = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final qr = _broken ? null : w.qr;
    final showNumber = w.value != null && (qr == null || !qr.qrOnly);
    return Column(key: ValueKey('${w.id}-way'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showNumber) _PayRow(key: ValueKey(w.id), icon: w.icon, title: w.title, value: w.value!, owner: w.owner),
      if (qr != null)
        Padding(
          padding: EdgeInsets.only(top: showNumber ? 0 : Sp.md, bottom: Sp.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!showNumber) ...[
              Text(tl('{0} — باسم {1}', [w.title, w.owner]), maxLines: 2, style: AppType.muted()),
              const SizedBox(height: Sp.sm),
            ],
            PayQrTile(
              key: ValueKey('${w.id}-qr'),
              url: qr.url,
              title: tl('باركود {0} — باسم {1}', [w.title, w.owner]),
              onBroken: () {
                if (mounted) setState(() => _broken = true);
              },
            ),
          ]),
        ),
      if (!showNumber && qr == null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.md),
          child: Text(tl('تعذّر تحميل باركود {0} — اسأل مديرك عن الرقم', [w.title]), style: AppType.muted()),
        ),
    ]);
  }
}

class _PayRow extends StatelessWidget {
  const _PayRow({super.key, required this.icon, required this.title, required this.value, required this.owner});
  final IconData icon;
  final String title;
  final String value;
  final String owner;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (context.mounted) unawaited(showSheetSnack(context, tl('نُسخ رقم {0}', [title]), isError: false));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.md),
          child: Row(children: [
            CircleAvatar(radius: 18, backgroundColor: AppTone.info.softBg, child: Icon(icon, size: 17, color: AppTone.info.fill)),
            const SizedBox(width: Sp.md),
            // الرقم بسطره تحت الاسم ويصغر ليتّسع — لا يُقصّ رقمٌ يُحوَّل إليه (المالك: «لا رقم يُقصّ»)
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tl('{0} — باسم {1}', [title, owner]), maxLines: 2, style: AppType.muted()),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(value, textDirection: TextDirection.ltr, style: AppType.bodyStrong(color: AppColors.textHi).copyWith(fontSize: 15)),
                ),
              ]),
            ),
            const SizedBox(width: Sp.sm),
            Icon(LucideIcons.copy300, size: 16, color: AppColors.textLow),
          ]),
        ),
      );
}

class _MyRequestCard extends StatelessWidget {
  const _MyRequestCard({required this.request, required this.parent, this.onCancel, this.onTap});
  final BalanceRequest request;
  final BalanceReqParent parent;
  final VoidCallback? onCancel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final d = r.done;
    return BalanceReqCard(
      key: ValueKey('balreq-mine-${r.id}'),
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: moneyText(balanceReqIqd(r.amount), style: AppType.amount(color: AppColors.textHi).copyWith(fontSize: 20)),
              ),
              const SizedBox(height: Sp.xs),
              Wrap(spacing: Sp.sm, runSpacing: Sp.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
                BalanceReqMethodChip(r),
                if (r.hasImage) ToneChip(label: tl('بوصل'), icon: LucideIcons.image300, dense: true),
                Text(balanceReqWhen(r.createdAt), style: AppType.muted()),
              ]),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          BalanceReqStatusChip(r),
          if (onTap != null) ...[
            const SizedBox(width: Sp.xs),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
            ),
          ],
        ]),
        if (d != null) ...[
          const SizedBox(height: Sp.md),
          BalanceReqHint(
            icon: LucideIcons.circleCheck300,
            tone: AppTone.success,
            text: [
              tl('{0} شحن {1}', [parent.title, balanceReqIqd(d.amount ?? r.amount)]),
              if (d.viaLabel.isNotEmpty) d.isLoan ? tl('آجل — دين عليك') : tl('استلمه {0}', [d.viaLabel]),
              if (d.balanceBefore != null && d.balanceAfter != null)
                tl('رصيدك {0} ← {1}', [balanceReqIqdSigned(d.balanceBefore!), balanceReqIqdSigned(d.balanceAfter!)]),
            ].join(' · '),
          ),
        ],
        // المرفوض: الحال «مرفوض» فوق تكفي — لا صندوق يكرّرها (المالك ٢٤ نوفمبر: «ميحتاج تظهر جوه مرفوضة وفوك مرفوضة»)؛ السبب
        // سطرٌ هادئ إن كتبه، وكاملاً بالتفاصيل
        if (r.status == 'rejected' && r.rejectReason != null) ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(key: ValueKey('balreq-reason-${r.id}'), icon: LucideIcons.messageSquareText300, text: tl('السبب: {0}', [r.rejectReason])),
        ],
        if (r.note != null) ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(icon: LucideIcons.stickyNote300, text: r.note!),
        ],
        if (onCancel != null) ...[
          const SizedBox(height: Sp.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: ValueKey('balreq-cancel-${r.id}'),
              onPressed: onCancel,
              icon: Icon(LucideIcons.x300, size: 16, color: AppColors.textMid),
              label: Text(tl('إلغاء الطلب'), style: AppType.label(color: AppColors.textMid)),
            ),
          ),
        ],
      ]),
    );
  }
}

// ─────────────── تفاصيل طلبه ───────────────

/// تفاصيل طلبه حين ينقر بطاقته (المالك ٢٤ نوفمبر: «الطلب المرفوض والناجح من ينقر عليه يظهر تاريخ الحركة وملخّص الحركة»): ما جرى
/// أوّلاً بتاريخه — «ملخّص الحركة» للمشحون (المبلغ، كيف سُجّل، رصيده قبل/بعد بإشارته)، الرفض وسببه، الإلغاء، الانتهاء، أو حاله — ثمّ
/// طلبه نفسه. كالموقع (lib/balance-requests.ts requestDetails).
Future<void> showMyBalanceRequestDetails(BuildContext context, BalanceRequest r, BalanceReqParent parent) => showAppSheet<void>(
      context: context,
      barrierColor: AppColors.scrim,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _MyDetailsSheet(request: r, parent: parent),
    );

class _MyDetailsSheet extends StatelessWidget {
  const _MyDetailsSheet({required this.request, required this.parent});
  final BalanceRequest request;
  final BalanceReqParent parent;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final d = r.done;
    final s = balanceReqStatus(r);
    final (String, List<SheetRowData>)? what = switch (r.status) {
      'done' when d != null => (
          tl('ملخّص الحركة'),
          [
            SheetRowData(label: tl('تاريخ الحركة'), value: balanceReqWhen(r.decidedAt)),
            SheetRowData(label: tl('شُحن لك'), value: balanceReqIqd(d.amount ?? r.amount), strong: true),
            SheetRowData(label: tl('كيف سُجّل'), value: d.isLoan ? 'آجل — دين عليك' : (d.viaLabel.isEmpty ? '—' : tl('استلمه {0}', [d.viaLabel]))),
            if (d.balanceBefore != null) SheetRowData(label: tl('رصيدك قبل'), value: balanceReqIqdSigned(d.balanceBefore!)),
            if (d.balanceAfter != null) SheetRowData(label: tl('رصيدك بعد'), value: balanceReqIqdSigned(d.balanceAfter!), strong: true),
            SheetRowData(label: tl('شحنه'), value: parent.title),
          ],
        ),
      'rejected' => (
          tl('الرفض'),
          [
            SheetRowData(label: tl('تاريخ الرفض'), value: balanceReqWhen(r.decidedAt)),
            SheetRowData(label: tl('السبب'), value: r.rejectReason ?? 'لم يذكر سبباً'),
            SheetRowData(label: tl('رفضه'), value: parent.title),
          ],
        ),
      'cancelled' => (
          tl('الإلغاء'),
          [SheetRowData(label: tl('تاريخ الإلغاء'), value: balanceReqWhen(r.decidedAt)), SheetRowData(label: tl('ألغاه'), value: 'أنت')],
        ),
      'expired' => (
          tl('انتهى بلا ردّ'),
          [
            SheetRowData(label: tl('تاريخ الانتهاء'), value: balanceReqWhen(r.decidedAt)),
            SheetRowData(label: tl('السبب'), value: 'مرّت ٧ أيّام بلا ردٍّ من مديرك'),
          ],
        ),
      'pending' => (tl('الحال'), [SheetRowData(label: tl('الحال'), value: 'بانتظار مديرك — يوصلك إشعار بردّه')]),
      'processing' => (tl('الحال'), [SheetRowData(label: tl('الحال'), value: 'قيد الشحن — مديرك يشحنه الآن')]),
      _ => null,
    };
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.handCoins300,
        title: tl('طلب {0}', [balanceReqIqd(r.amount)]),
        subtitle: '${r.methodLabel.isEmpty ? r.payMethod : r.methodLabel} · ${s.label}',
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (what != null) ...[
          SheetSection(
            key: ValueKey('balreq-details-${r.status}'),
            label: what.$1,
            child: _DetailRows(what.$2),
          ),
          const SizedBox(height: Sp.lg),
        ],
        SheetSection(
          key: const ValueKey('balreq-details-request'),
          label: tl('طلبك'),
          child: _DetailRows([
            SheetRowData(label: tl('رقم الطلب'), value: '#${r.id}'),
            SheetRowData(label: tl('تاريخ الطلب'), value: balanceReqWhen(r.createdAt)),
            SheetRowData(label: tl('المبلغ المطلوب'), value: balanceReqIqd(r.amount)),
            SheetRowData(label: tl('كيف دفعت'), value: r.methodLabel.isEmpty ? r.payMethod : r.methodLabel),
            if (r.hasImage) SheetRowData(label: tl('الوصل'), value: r.imageLive ? 'مرفق' : 'مرفق — حُذفت صورته بعد ٧ أيّام'),
            if (r.note != null) SheetRowData(label: tl('ملاحظتك'), value: r.note!),
          ]),
        ),
      ]),
    );
  }
}

/// صفوف التفاصيل: التسمية بعرضها كاملةً والقيمة تلتفّ بما بقي (تاريخ، سبب الرفض، ملاحظة) — SheetRowsGroup للأرقام القصيرة يقصّ
/// التسمية بجانب قيمةٍ طويلة (٣٢٠ × ١٫٢: «تاريخ الطلب…»). القيمة باتّجاه السطر العربيّ (الأرقام والتواريخ تبقى بترتيبها).
class _DetailRows extends StatelessWidget {
  const _DetailRows(this.rows);
  final List<SheetRowData> rows;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, color: AppColors.divider),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rows[i].label, style: AppType.body(color: AppColors.textLabel)),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Text(
                  rows[i].value,
                  textAlign: TextAlign.end,
                  maxLines: 8,
                  style: AppType.body(color: rows[i].valueColor ?? AppColors.textHi)
                      .copyWith(fontWeight: rows[i].strong ? FontWeight.w700 : FontWeight.w600),
                ),
              ),
            ]),
          ),
        ],
      ]),
    );
  }
}

// ─────────────── نافذة الطلب ───────────────

/// «طلب رصيد»: المبلغ + «كيف دفعت؟» (حوّلت له: زين كاش/ماستر/أخرى بصورة الحوالة؛ بلا حوالة: كاش باليد/آجل) + ملاحظة.
/// المرجع ثابتٌ للنافذة: إعادة الإرسال بعد ردٍّ ضاع تعيد الطلب نفسه (الخادم).
Future<bool?> showBalanceRequestSheet(BuildContext context, BalanceReqMe me, {TicketImagePicker pickImage = pickTicketImage}) =>
    showAppSheet<bool>(
      context: context,
      barrierColor: AppColors.scrim,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RequestSheet(me: me, pickImage: pickImage),
    );

String newBalanceRequestRef() {
  final r = math.Random.secure();
  final rand = List.generate(10, (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[r.nextInt(36)]).join();
  return 'br-${DateTime.now().millisecondsSinceEpoch}-$rand';
}

class _RequestSheet extends StatefulWidget {
  const _RequestSheet({required this.me, required this.pickImage});
  final BalanceReqMe me;
  final TicketImagePicker pickImage;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<_RequestSheet> {
  final _amountCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final String _ref = newBalanceRequestRef();
  int _amount = 0;
  String? _method;
  Uint8List? _image;
  bool _picking = false;
  bool _sending = false;

  static const _quick = [100000, 250000, 500000, 1000000];
  bool get _transfer => _method == 'zaincash' || _method == 'master' || _method == 'other';

  String? get _problem {
    if (_amount < 1000) return tl('اكتب المبلغ (1,000 أو أكثر)');
    if (_method == null) return tl('اختر كيف دفعت');
    if (_method == 'other' && _nameCtrl.text.trim().isEmpty) return tl('اكتب اسم الطريقة (أخرى)');
    if (_transfer && _image == null) return tl('أرفق صورة الحوالة');
    return null;
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _setAmount(int v) {
    _amountCtrl.text = formatIQD(v);
    setState(() => _amount = v);
  }

  Future<void> _pick() async {
    if (_picking) return;
    final camera = await askTicketImageSource(context);
    if (camera == null || !mounted) return;
    setState(() => _picking = true);
    try {
      final bytes = await widget.pickImage(camera: camera);
      if (bytes != null && mounted) setState(() => _image = bytes);
    } on TicketImageError catch (e) {
      if (mounted) unawaited(showSheetSnack(context, e.message, isError: true));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _send() async {
    final p = _problem;
    if (p != null) {
      unawaited(showSheetSnack(context, p, isError: true));
      return;
    }
    setState(() => _sending = true);
    final r = await BalanceRequestsApi.create(
      clientRef: _ref,
      amount: _amount,
      payMethod: _method!,
      payName: _method == 'other' ? _nameCtrl.text : null,
      note: _noteCtrl.text,
      imageJpeg: _transfer ? _image : null,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (!r.ok) {
      unawaited(showSheetSnack(context, r.message ?? tl('تعذّر إرسال الطلب'), isError: true));
      return;
    }
    Navigator.of(context).pop(true);
  }

  Widget _methodChip(String key, String label, IconData icon) => SheetQuickChip(
        key: ValueKey('balreq-method-$key'),
        label: label,
        icon: icon,
        selected: _method == key,
        enabled: !_sending,
        onTap: () => setState(() {
          _method = key;
          if (!_transfer) _image = null;
        }),
      );

  @override
  Widget build(BuildContext context) {
    final parent = widget.me.parent!;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.handCoins300,
        title: tl('طلب رصيد'),
        subtitle: tl('من {0} — يوصله إشعار فوراً', [parent.title]),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetSection(
          label: tl('المبلغ'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AmountShorthandBox(
              controller: _amountCtrl,
              child: AmountTextField(
                key: const ValueKey('balreq-amount'),
                controller: _amountCtrl,
                enabled: !_sending,
                onValue: (v) => setState(() => _amount = v.round()),
              ),
            ),
            const SizedBox(height: Sp.sm),
            Wrap(spacing: 7, runSpacing: 7, children: [
              for (final q in _quick)
                SheetQuickChip(
                  key: ValueKey('balreq-quick-$q'),
                  label: formatIQD(q),
                  selected: _amount == q,
                  enabled: !_sending,
                  onTap: () => _setAmount(q),
                ),
            ]),
          ]),
        ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('كيف دفعت؟'),
          footnote: tl('مديرك يشوف اختيارك ويأكّده عند الشحن'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('حوّلت له'), style: AppType.muted()),
            const SizedBox(height: Sp.xs),
            Wrap(spacing: 7, runSpacing: 7, children: [
              _methodChip('zaincash', tl('زين كاش'), LucideIcons.smartphone300),
              _methodChip('master', tl('ماستر كارد'), LucideIcons.creditCard300),
              _methodChip('other', tl('أخرى'), LucideIcons.landmark300),
            ]),
            const SizedBox(height: Sp.sm),
            Text(tl('بلا حوالة'), style: AppType.muted()),
            const SizedBox(height: Sp.xs),
            Wrap(spacing: 7, runSpacing: 7, children: [
              _methodChip('cash', tl('كاش باليد'), LucideIcons.banknote300),
              _methodChip('loan', tl('آجل — دين عليّ'), LucideIcons.hourglass300),
            ]),
            if (_method == 'other') ...[
              const SizedBox(height: Sp.sm),
              SheetNoteField(
                key: const ValueKey('balreq-other-name'),
                controller: _nameCtrl,
                hint: tl('اسم الطريقة (مثلاً: آسيا حوالة)'),
                maxLength: 40,
                maxLines: 1,
                enabled: !_sending,
                icon: LucideIcons.landmark300,
              ),
            ],
          ]),
        ),
        if (_transfer) ...[
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('صورة الحوالة'),
            hint: tl('للحوالة وحدها'),
            child: _ImagePickBox(image: _image, busy: _picking, enabled: !_sending, onPick: _pick),
          ),
        ],
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('ملاحظة'),
          child: SheetNoteField(
            key: const ValueKey('balreq-note'),
            controller: _noteCtrl,
            hint: tl('رقم العمليّة أو أيّ شيءٍ يفيد مديرك'),
            maxLength: 200,
            enabled: !_sending,
          ),
        ),
      ]),
      footer: SheetFooterBar(
        key: const ValueKey('balreq-send'),
        label: _amount >= 1000 ? tl('إرسال الطلب — {0}', [balanceReqIqd(_amount)]) : tl('إرسال الطلب'),
        icon: LucideIcons.send300,
        busy: _sending,
        onPressed: _send,
      ),
    );
  }
}

class _ImagePickBox extends StatelessWidget {
  const _ImagePickBox({required this.image, required this.busy, required this.enabled, required this.onPick});
  final Uint8List? image;
  final bool busy;
  final bool enabled;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final img = image;
    return Row(children: [
      Container(
        width: 96,
        height: 120,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.icon),
          border: Border.all(color: AppColors.border),
        ),
        child: img == null
            ? Icon(LucideIcons.imagePlus300, color: AppColors.textLow)
            : Image.memory(
                img,
                key: const ValueKey('balreq-image-preview'),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Icon(LucideIcons.imageOff300, color: AppColors.textLow),
              ),
      ),
      const SizedBox(width: Sp.md),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(img == null ? tl('لم تُرفق صورة بعد') : tl('صورة الحوالة جاهزة'), style: AppType.bodyStrong(color: AppColors.textHi)),
          const SizedBox(height: Sp.sm),
          OutlinedButton.icon(
            key: const ValueKey('balreq-pick-image'),
            onPressed: enabled && !busy ? onPick : null,
            icon: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(LucideIcons.camera300, size: 18, color: AppColors.textHi),
            label: Text(img == null ? tl('أرفق الصورة') : tl('تغيير الصورة'), style: AppType.button(color: AppColors.textHi)),
          ),
        ]),
      ),
    ]);
  }
}
