import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/renew_requests_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../models/subscriber.dart';
import '../../services/merged_mode.dart';
import '../../services/notification_router.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../subscribers/subscriber_detail_screen.dart';
import 'renew_requests_screen.dart';
import '../../services/transfer_pay.dart';
import '../../services/employee_visibility.dart';
import '../../widgets/company_tag.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «طلبات التفعيل» (٤ نوفمبر — المالك): بطاقة الطلب، صورة التحويل (تكبيرٌ بملء الشاشة)، النافذة السريعة (من الجرس والإشعار)،
/// وقسمها في صندوق الإشعارات (حين يوجد طلبٌ وحده — المالك: «في حال اكو طلب يظهر بالجرس»).

String renewMonthsLabel(int? n) => n == 1 ? tl('شهر') : n == 2 ? tl('شهرين') : (n == null ? '' : tl('{0} أشهر', [n]));

String renewPayLabel(String? m) => switch (m) {
      'zaincash' => tl('زين كاش'),
      'master' => tl('ماستر'),
      'other' => tl('تحويل آخر'),
      'credit' => tl('بالآجل'),
      _ => '',
    };

const renewRejectReasons = <String>[
  'لم يصل التحويل',
  'المبلغ غير صحيح',
  'صورة التحويل غير واضحة',
  'الباقة غير متاحة — تواصل معي',
];

/// أسباب رفض طلب «بالآجل» (٨ ديسمبر).
const creditRejectReasons = <String>[
  'لا يوجد تفعيل بالآجل حالياً',
  'سدّد دينك السابق أوّلاً',
  'تواصل معي',
];

/// أسباب رفض طلب «تسديد ديونك» (بلا الباقة).
const debtRejectReasons = <String>[
  'لم يصل التحويل',
  'المبلغ غير صحيح',
  'صورة التحويل غير واضحة',
];

({String label, Color fg, Color bg, IconData icon}) renewStatusMeta(String status, {bool debt = false}) => switch (status) {
      'pending' => (label: tl('بانتظارك'), fg: AppColors.warningOnSoft, bg: AppColors.warningSoftBg, icon: LucideIcons.hourglass300),
      'accepted' => (label: tl('مقبول'), fg: AppColors.info, bg: AppColors.infoSoftBg, icon: LucideIcons.clock300),
      'done' => (label: debt ? tl('تمّ التسديد') : tl('تمّ التفعيل'), fg: AppColors.success, bg: AppColors.successSoftBg, icon: LucideIcons.circleCheck300),
      'rejected' => (label: tl('مرفوض'), fg: AppColors.dangerOnSoft, bg: AppColors.dangerSoftBg, icon: LucideIcons.circleX300),
      'cancelled' => (label: tl('ألغاه المشترك'), fg: AppColors.textMid, bg: AppColors.surfaceSunken, icon: LucideIcons.x300),
      _ => (label: tl('انتهت مهلته'), fg: AppColors.textMid, bg: AppColors.surfaceSunken, icon: LucideIcons.clock300),
    };

/// «Fiber 50 · ٣ أشهر · 105,000 د.ع» — كلّ مقطعٍ معزول (اسم باقةٍ لاتينيّ بجوار رقمٍ لا يلتصقان فينقلب الترتيب).
String renewSummary(RenewRequest r) => isoJoin([
      if (r.isDebt) tl('تسديد دين') else ...[r.packageName ?? '', renewMonthsLabel(r.months), if (r.isCredit) tl('بالآجل')],
      if (r.amount != null) '$kCurrencyCode ${formatIQD(r.amount!)}',
    ], ' · ');

/// سطر الذكاء بلا رمز الخادم في أوّله (⚠️ ✅ ℹ️) — الأيقونة تقوم مقامه.
String renewAiText(String s) => s.replaceFirst(RegExp(r'^\s*(?:⚠️|⚠|✅|ℹ️|ℹ)\s*'), '');

String _initials(String name) {
  final w = name.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).take(2).map((x) => x.characters.first).join();
  return w.isEmpty ? tl('؟') : w;
}

class RenewStatusChip extends StatelessWidget {
  const RenewStatusChip({super.key, required this.status, this.debt = false});
  final String status;
  final bool debt;

  @override
  Widget build(BuildContext context) {
    final m = renewStatusMeta(status, debt: debt);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
      decoration: BoxDecoration(color: m.bg, borderRadius: BorderRadius.circular(R.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(m.icon, size: 12, color: m.fg),
        const SizedBox(width: 4),
        Text(m.label, style: AppType.micro(color: m.fg).copyWith(fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.title, required this.status, this.size = 40});
  final String title;
  final String status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final m = renewStatusMeta(status);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: m.bg, shape: BoxShape.circle),
      child: Text(_initials(title), style: AppType.bodyBold(color: m.fg).copyWith(fontSize: size * 0.34)),
    );
  }
}

/// صفٌّ مختصر — صندوق الإشعارات وقائمة «طلبات التفعيل».
class RenewRequestTile extends StatelessWidget {
  const RenewRequestTile({super.key, required this.request, required this.onTap});
  final RenewRequest request;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = request;
    return Look.shadowed(radius: R.lg, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      child: InkWell(
        key: ValueKey('renew-tile-${r.id}'),
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.lg)),
            border: Border.all(color: r.isPending ? AppColors.warningSoftBorder : AppColors.border),
          ),
          child: Row(children: [
            _Avatar(title: r.title, status: r.status, size: 38),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  ),
                  const SizedBox(width: Sp.sm),
                  RenewStatusChip(status: r.status, debt: r.isDebt),
                ]),
                const SizedBox(height: 2),
                Row(children: [
                  if (r.ai?.isWarn == true) ...[
                    Icon(LucideIcons.triangleAlert300, key: const ValueKey('renew-tile-ai-warn'), size: 13, color: AppColors.warningOnSoft),
                    const SizedBox(width: 3),
                  ],
                  Expanded(
                    child: Text(renewSummary(r), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
                  ),
                ]),
                if (r.createdAt != null)
                  Text(timeAgoAr(r.createdAt), style: AppType.micro(color: AppColors.textLow)),
              ]),
            ),
            const SizedBox(width: Sp.xs),
            Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
          ]),
        ),
      ),
    ));
  }
}

/// صورة التحويل: من الخادم بالتوثيق (ذاكرة الجلسة)، والنقر يكبّرها بملء الشاشة. حُذفت ⇒ سطرٌ يقول ذلك.
class RenewReceiptImage extends StatefulWidget {
  const RenewReceiptImage({super.key, required this.request, this.height = 220, this.openCompany = false, this.companyKey});
  final RenewRequest request;
  final double height;

  /// طلب الشركة المفتوحة صراحةً ([RenewRequestDetails.openCompany]).
  final bool openCompany;

  /// شركة الطلب في «كل الشركات» ([RenewRequestDetails.companyKey]) — صورته تُقرأ بمفتاحها صراحةً.
  final String? companyKey;

  @override
  State<RenewReceiptImage> createState() => _RenewReceiptImageState();
}

class _RenewReceiptImageState extends State<RenewReceiptImage> {
  Uint8List? _bytes;
  bool _gone = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!widget.request.imageAvailable) {
      setState(() {
        _gone = true;
        _loading = false;
      });
      return;
    }
    Future<({Uint8List? bytes, bool gone})> load() => RenewRequestsApi.image(widget.request.id);
    final key = widget.companyKey;
    final r = await (widget.openCompany ? CompanyRoute.runOpen(load) : key != null ? CompanyRoute.pin(key, load) : load());
    if (!mounted) return;
    setState(() {
      _bytes = r.bytes;
      _gone = r.gone;
      _loading = false;
    });
  }

  String? _leftLabel() {
    final at = widget.request.imageExpiresAt;
    if (at == null) return null;
    final m = at.difference(DateTime.now()).inMinutes;
    if (m <= 0) return null;
    if (m < 60) return tl('تُحذف الصورة بعد {0}', [arMinutes(m)]);
    return tl('تُحذف الصورة بعد {0}', [arHours((m / 60).round())]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_gone) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          Icon(LucideIcons.imageOff300, size: 16, color: AppColors.textLow),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('حُذفت صورة التحويل تلقائيّاً بعد ٢٤ ساعة'), style: AppType.muted(color: AppColors.textMid))),
        ]),
      );
    }
    final b = _bytes;
    final left = _leftLabel();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Material(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('renew-receipt'),
          onTap: b == null ? null : () => _openViewer(context, b, widget.request.title),
          child: SizedBox(
            height: widget.height,
            child: b != null
                ? Stack(fit: StackFit.expand, children: [
                    Image.memory(b, fit: BoxFit.contain, gaplessPlayback: true),
                    PositionedDirectional(
                      start: Sp.sm,
                      bottom: Sp.sm,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 4),
                        decoration: BoxDecoration(color: AppColors.scrim, borderRadius: BorderRadius.circular(R.pill)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(LucideIcons.zoomIn300, size: 14, color: AppColors.onBrand),
                          const SizedBox(width: 4),
                          Text(tl('تكبير'), style: AppType.micro(color: AppColors.onBrand)),
                        ]),
                      ),
                    ),
                  ])
                : Center(
                    child: _loading
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(LucideIcons.imageOff300, size: 16, color: AppColors.textLow),
                            const SizedBox(width: Sp.xs),
                            Text(tl('تعذّر عرض الصورة'), style: AppType.muted(color: AppColors.textMid)),
                          ]),
                  ),
          ),
        ),
      ),
      if (left != null) ...[
        const SizedBox(height: Sp.xs),
        Text(left, style: AppType.micro(color: AppColors.textLow)),
      ],
    ]);
  }
}

/// عارض صورة حوالةٍ بملء الشاشة لغير طلبات التجديد أيضاً («المتجر: الدفع»، ٢٥ نوفمبر) — [title] كما يُعرض.
void openTransferImageViewer(BuildContext context, Uint8List bytes, String title) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: false,
    barrierColor: AppColors.scrim,
    pageBuilder: (ctx, _, __) => _ReceiptViewer(bytes: bytes, title: title),
  ));
}

void _openViewer(BuildContext context, Uint8List bytes, String name) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: false,
    barrierColor: AppColors.scrim,
    pageBuilder: (ctx, _, __) => _ReceiptViewer(bytes: bytes, title: tl('صورة التحويل — {0}', [name])),
  ));
}

class _ReceiptViewer extends StatelessWidget {
  const _ReceiptViewer({required this.bytes, required this.title});
  final Uint8List bytes;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scrim,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.sm, Sp.sm),
            child: Row(children: [
              Expanded(
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.onBrand)),
              ),
              IconButton(
                key: const ValueKey('renew-viewer-close'),
                tooltip: tl('إغلاق'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(LucideIcons.x300, color: AppColors.onBrand),
              ),
            ]),
          ),
          Expanded(
            child: InteractiveViewer(
              minScale: 1,
              maxScale: 5,
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// تفاصيل الطلب والإجراءات — داخل النافذة السريعة وصفحة القائمة. [onChanged] بعد كلّ إجراءٍ نجح (الطلب كما صار).
class RenewRequestDetails extends StatefulWidget {
  const RenewRequestDetails({
    super.key,
    required this.request,
    this.onChanged,
    this.onOpenSubscriber,
    this.imageHeight = 260,
    this.readOnlyCompany,
    this.openCompany = false,
    this.companyKey,
  });
  final RenewRequest request;

  /// «كل الشركات» (١١ ديسمبر — الدفعة د): شركة القائمة لحظة فتح الطلب (null = المفتوحة) — الصورة والقبول والرفض و«تمّ» لها
  /// صراحةً ([CompanyRoute.pin])، واسمها ظاهرٌ فوق الأزرار، وصفحة مشتركه من قائمتها هي.
  final String? companyKey;

  /// طلبٌ للشركة المفتوحة (من الجرس أو الإشعار أو لافتته — ٩ نوفمبر، كمحادثة التذكرة): الصورة والقبول والرفض و«تمّ» لها صراحةً
  /// ([CompanyRoute.runOpen]) ولو بقي تحتها قسمٌ موجَّهٌ لشركةٍ أخرى ببادئةٍ تطابق («طلبات التفعيل» أو «بوابة المشترك»). false =
  /// كما هو (القائمة في قسمها: لشركة القسم).
  final bool openCompany;

  /// «كل الشركات» (٨ نوفمبر): طلبٌ من شركةٍ غير المفتوحة للعرض هنا — لا قبول ولا رفض ولا «تمّ» ولا فتح مشتركه؛ سطرٌ يقول ذلك
  /// باسمها. منذ ١١ ديسمبر: حين لا يقبل الخادم قراراتها الموجَّهة الآن (أو صفحةٌ ليست صفحة الموظّف الحاليّة) وحده. null = تُحسم من هنا.
  final String? readOnlyCompany;
  final void Function(RenewRequest r, String action)? onChanged;
  final VoidCallback? onOpenSubscriber;
  final double imageHeight;

  @override
  State<RenewRequestDetails> createState() => _RenewRequestDetailsState();
}

class _RenewRequestDetailsState extends State<RenewRequestDetails> {
  late RenewRequest _r = widget.request;
  String? _busy;

  @override
  void didUpdateWidget(covariant RenewRequestDetails old) {
    super.didUpdateWidget(old);
    if (old.request != widget.request) _r = widget.request;
  }

  Future<void> _act(String action, {String? reason}) async {
    setState(() => _busy = action);
    Future<({bool ok, String? message, RenewRequest? request})> act() => RenewRequestsApi.act(_r.id, action, reason: reason);
    final key = widget.companyKey;
    // بشركة الطلب صراحةً: المفتوحة (من الجرس)، أو شركة القائمة بمفتاحها، أو كما هو في قسم المفتوحة
    final res = await (widget.openCompany ? CompanyRoute.runOpen(act) : key != null ? CompanyRoute.pin(key, act) : act());
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (res.request != null) _r = res.request!;
    });
    // الجرس للمفتوحة وحدها — قرارٌ على طلب شركةٍ أخرى لا يكتب عدّادها فوقه
    if (key == null) unawaited(RenewRequestsState.ensureFresh(force: true));
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!res.ok) {
      messenger?.showSnackBar(SnackBar(content: Text(res.message ?? tl('تعذّر الآن — حاول مرّة ثانية')), backgroundColor: AppColors.errorFill));
      return;
    }
    final debt = _r.isDebt;
    messenger?.showSnackBar(SnackBar(
      content: Text(action == 'accept'
          ? (debt ? tl('قُبل الطلب وأُبلغ المشترك — سجّل التسديد الآن') : tl('قُبل الطلب وأُبلغ المشترك — جدّد اشتراكه الآن'))
          : action == 'reject'
              ? tl('رُفض الطلب وأُبلغ المشترك بالسبب')
              : (debt ? tl('أُبلغ المشترك: «تم تسديد دينك»') : tl('أُبلغ المشترك: «تم تفعيل اشتراكك بنجاح»'))),
      backgroundColor: AppColors.brand,
    ));
    widget.onChanged?.call(_r, action);
  }

  Future<void> _reject() async {
    final reason = await showRenewRejectSheet(context, _r.title, reasons: _r.isDebt ? debtRejectReasons : _r.isCredit ? creditRejectReasons : renewRejectReasons);
    if (reason == null || !mounted) return;
    await _act('reject', reason: reason);
  }

  Future<void> _done() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_r.isDebt ? tl('سجّلت تسديد {0}؟', [_r.title]) : tl('جدّدت اشتراك {0}؟', [_r.title]),
            style: AppType.sheetTitle(color: AppColors.textHi)),
        content: Text(
            _r.isDebt
                ? tl('يصله «تم تسديد دينك». إن سجّلت التسديد من صفحة المشترك فلا داعي — يُبلَّغ وحده خلال دقيقة بالمبلغ المسجَّل.')
                : tl('يصله «تم تفعيل اشتراكك بنجاح». إن جدّدت من صفحة المشترك فلا داعي — يُبلَّغ وحده خلال دقيقة.'),
            style: AppType.body(color: AppColors.textBody)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('renew-done-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_r.isDebt ? tl('نعم، تمّ التسديد') : tl('نعم، تمّ التفعيل')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _act('done');
  }

  Widget _chip(IconData icon, String text, {Color? fg, Color? bg}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 5),
        decoration: BoxDecoration(color: bg ?? AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.sm)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: fg ?? AppColors.textMid),
          const SizedBox(width: 5),
          Flexible(child: Text(text, style: AppType.label(color: fg ?? AppColors.textBody).copyWith(fontWeight: FontWeight.w600))),
        ]),
      );

  Widget _note(Color bg, Color fg, String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.md)),
        child: Text(text, style: AppType.label(color: fg).copyWith(height: 1.5)),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = _r;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Avatar(title: r.title, status: r.status),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.title, style: AppType.cardTitleBold(color: AppColors.textHi)),
            if (Sees.usernames && r.username != null && r.username != r.title)
              Text(r.username!, textDirection: TextDirection.ltr, style: AppType.muted(color: AppColors.textMid)),
          ]),
        ),
        RenewStatusChip(status: r.status, debt: r.isDebt),
      ]),
      const SizedBox(height: Sp.md),
      Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
        if (r.isDebt)
          _chip(LucideIcons.wallet300, tl('تسديد دين'), fg: AppColors.warningOnSoft, bg: AppColors.warningSoftBg)
        else
          _chip(LucideIcons.package300, isoJoin([r.packageName ?? tl('باقته'), renewMonthsLabel(r.months)], ' · '),
              fg: AppColors.brand, bg: AppColors.brandSoftBg),
        _chip(LucideIcons.banknote300, r.amount != null ? '$kCurrencyCode ${formatIQD(r.amount!)}' : tl('المبلغ غير معروف'),
            fg: r.amount != null ? AppColors.success : null, bg: r.amount != null ? AppColors.successSoftBg : null),
        if (r.isCredit)
          _chip(LucideIcons.handCoins300, renewPayLabel(r.payMethod), fg: AppColors.warningOnSoft, bg: AppColors.warningSoftBg)
        else if (renewPayLabel(r.payMethod).isNotEmpty)
          _chip(LucideIcons.smartphone300, renewPayLabel(r.payMethod), fg: AppColors.info, bg: AppColors.infoSoftBg),
      ]),
      // «زيادة الآجل» (٩ ديسمبر): ما رآه المشترك وقت طلبه — داخل المبلغ أعلاه، والتفعيل يحسبه كما رآه (يقدر المدير يزيله بالنافذة)
      // («ما يراه الموظّف»: لا سطر لمن أُخفي عنه السعر)
      if (r.isCredit && (r.creditFee ?? 0) > 0 && Sees.prices) ...[
        const SizedBox(height: Sp.xs),
        Text(
          key: ValueKey('renew-credit-fee-${r.id}'),
          (r.months ?? 1) > 1
              ? tl('منها زيادة الآجل {0} ({1} لكلّ شهر)', [
                  iso('$kCurrencyCode ${formatIQD(r.creditFee! * r.months!)}'),
                  iso('$kCurrencyCode ${formatIQD(r.creditFee!)}'),
                ])
              : tl('منها زيادة الآجل {0}', [iso('$kCurrencyCode ${formatIQD(r.creditFee!)}')]),
          style: AppType.muted(color: AppColors.warningOnSoft),
        ),
      ],
      // «بالآجل»: دينه وقت الطلب (null = تعذّرت قراءته) — يقرّر به الوكيل
      if (r.isCredit) ...[
        const SizedBox(height: Sp.xs),
        Text(
          key: const ValueKey('renew-credit-debt'),
          r.debtBefore == null
              ? tl('دينه الحالي غير معروف — راجعه من صفحة المشترك')
              : r.debtBefore! > 0
                  ? tl('عليه دينٌ سابق {0} وقت الطلب', [iso('$kCurrencyCode ${formatIQD(r.debtBefore!)}')])
                  : tl('لا دين عليه وقت الطلب'),
          style: AppType.muted(color: AppColors.textMid),
        ),
      ],
      if (r.isDebt && r.debtBefore != null) ...[
        const SizedBox(height: Sp.xs),
        Text(
          tl('دينه وقت الطلب {0} — {1}', [iso('$kCurrencyCode ${formatIQD(r.debtBefore!)}'), r.amount != null && r.amount! < r.debtBefore! ? tl('يسدّد جزءاً منه') : tl('كامل دينه')]),
          style: AppType.muted(color: AppColors.textMid),
        ),
      ],
      if (!r.isDebt && !r.samePackage && (r.currentPackage ?? '').isNotEmpty) ...[
        const SizedBox(height: Sp.xs),
        Text(tl('يريد التغيير من باقته {0}', [iso(r.currentPackage!)]), style: AppType.muted(color: AppColors.textMid)),
      ],
      if ((r.note ?? '').isNotEmpty) ...[
        const SizedBox(height: Sp.sm),
        _note(AppColors.surfaceSunken, AppColors.textBody, r.note!),
      ],
      if (r.createdAt != null) ...[
        const SizedBox(height: Sp.sm),
        Text('${timeAgoAr(r.createdAt)}${r.via == 'web' ? ' · من الموقع' : ''}', style: AppType.micro(color: AppColors.textLow)),
      ],
      if (r.isCredit && r.isOpen) ...[
        const SizedBox(height: Sp.md),
        Container(
          key: ValueKey('renew-credit-note-${r.id}'),
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.md)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(LucideIcons.handCoins300, size: 16, color: AppColors.warningOnSoft),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Text(tl('طلب تفعيلٍ بالآجل — لم يحوّل. إن فعّلته يُسجَّل المبلغ ديناً عليه (الدفع «دين» بشاشة التفعيل).'),
                  style: AppType.label(color: AppColors.warningOnSoft).copyWith(height: 1.5)),
            ),
          ]),
        ),
      ] else if (!r.isCredit && (r.isOpen || r.status == 'done' || r.status == 'rejected')) ...[
        const SizedBox(height: Sp.md),
        RenewReceiptImage(
            key: ValueKey('receipt-${r.id}'), request: r, height: widget.imageHeight, openCompany: widget.openCompany, companyKey: widget.companyKey),
      ],
      // «فحص صورة الحوالة بالذكاء» (١٨ نوفمبر — تنبيهٌ لا رفض): سطور الخادم بلون مستواها، و«نفحص…» أثناء الفحص
      if (r.isOpen && r.ai != null && r.ai!.status == 'pending') ...[
        const SizedBox(height: Sp.sm),
        Row(key: const ValueKey('renew-ai-pending'), children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Sp.sm),
          Text(tl('نفحص صورة التحويل بالذكاء…'), style: AppType.muted(color: AppColors.textMid)),
        ]),
      ],
      if (r.isOpen && r.ai != null && r.ai!.status == 'done' && r.ai!.lines.isNotEmpty) ...[
        const SizedBox(height: Sp.sm),
        Container(
          key: ValueKey('renew-ai-${r.ai!.level ?? 'info'}'),
          width: double.infinity,
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: r.ai!.level == 'warn' ? AppColors.warningSoftBg : (r.ai!.level == 'ok' ? AppColors.successSoftBg : AppColors.surfaceSunken),
            borderRadius: BorderRadius.circular(R.md),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(LucideIcons.sparkles300, size: 14, color: AppColors.textMid),
              const SizedBox(width: 4),
              Text(tl('فحص الصورة بالذكاء'), style: AppType.micro(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 4),
            // أيقونة التطبيق بمستوى السطر بدل رمز الخادم (⚠️/✅/ℹ️): رسمٌ واحد على كلّ جهاز — ويندوز وخطوط الاختبار بلا إيموجي
            for (final l in r.ai!.lines)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(
                      l.level == 'warn' ? LucideIcons.triangleAlert300 : (l.level == 'ok' ? LucideIcons.circleCheck300 : LucideIcons.info300),
                      size: 14,
                      color: l.level == 'warn' ? AppColors.warningOnSoft : (l.level == 'ok' ? AppColors.success : AppColors.textMid),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(renewAiText(l.text),
                        style: AppType.label(
                          color: l.level == 'warn' ? AppColors.warningOnSoft : (l.level == 'ok' ? AppColors.success : AppColors.textBody),
                        ).copyWith(height: 1.5, fontWeight: l.level == 'warn' ? FontWeight.w600 : FontWeight.w400)),
                  ),
                ]),
              ),
          ]),
        ),
      ],
      if (r.status == 'accepted') ...[
        const SizedBox(height: Sp.md),
        _note(AppColors.infoSoftBg, AppColors.info,
            r.isDebt
                ? tl('قبلته{0} — سجّل التسديد من صفحة المشترك («تسديد دين»)، ويُبلَّغ تلقائيّاً «تم تسديد دينك» بالمبلغ المسجَّل.', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])
                : r.isCredit
                    ? tl('قبلته{0} — فعّله بالآجل من صفحة المشترك، ويُبلَّغ تلقائيّاً «تم تفعيل اشتراكك بنجاح».', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])
                    : tl('قبلته{0} — جدّد اشتراكه من صفحة المشترك، ويُبلَّغ تلقائيّاً «تم تفعيل اشتراكك بنجاح».', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])),
      ],
      if (r.status == 'done') ...[
        const SizedBox(height: Sp.md),
        _note(AppColors.successSoftBg, AppColors.success,
            r.isDebt
                ? (r.doneSource == 'detected'
                    ? tl('سُجّل تسديد{0} وأُبلغ تلقائيّاً', [r.paidAmount != null ? ' ${iso('$kCurrencyCode ${formatIQD(r.paidAmount!)}')}' : tl('ه')])
                    : tl('أُبلغ بالتسديد{0}', [r.decidedBy != null ? ' (${r.decidedBy})' : '']))
                : r.doneSource == 'detected'
                    ? tl('فُعّل اشتراكه وأُبلغ تلقائيّاً')
                    : tl('أُبلغ بالتفعيل{0}', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])),
      ],
      if (r.status == 'rejected') ...[
        const SizedBox(height: Sp.md),
        _note(AppColors.dangerSoftBg, AppColors.dangerOnSoft, tl('رُفض{0}', [r.rejectReason != null ? ': ${r.rejectReason}' : ''])),
      ],
      const SizedBox(height: Sp.lg),
      // «كل الشركات»: طلب شركةٍ غير المفتوحة تُحسم قراراته من هنا ⇒ اسمها ظاهرٌ فوق الأزرار
      if (widget.companyKey != null && widget.readOnlyCompany == null) ...[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: RowCompanyTag(key: const ValueKey('renew-company'), companyKey: widget.companyKey),
        ),
        const SizedBox(height: Sp.sm),
      ],
      if (widget.readOnlyCompany != null)
        _note(AppColors.warningSoftBg, AppTone.warning.onSoft,
            tl('«{0}» للعرض هنا — القبول والرفض و«تمّ التفعيل» من صفحتها (بدّل إليها)', [widget.readOnlyCompany])),
      if (r.isPending && widget.readOnlyCompany == null)
        SizedBox(
          height: H.button,
          child: FilledButton.icon(
            key: const ValueKey('renew-accept'),
            onPressed: _busy != null ? null : () => _act('accept'),
            icon: _busy == 'accept'
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
                : const Icon(LucideIcons.check300, size: 18),
            label: Text(tl('قبول')),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brand,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
            ),
          ),
        ),
      if (r.isOpen && widget.readOnlyCompany == null) ...[
        if (r.isPending) const SizedBox(height: Sp.sm),
        Row(children: [
          Expanded(
            child: SizedBox(
              height: 46,
              child: OutlinedButton.icon(
                key: const ValueKey('renew-done'),
                onPressed: _busy != null ? null : _done,
                icon: const Icon(LucideIcons.circleCheck300, size: 17),
                label: Text(r.isDebt ? tl('تمّ التسديد') : tl('تمّ التفعيل')),
                style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button))),
              ),
            ),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: SizedBox(
              height: 46,
              child: OutlinedButton.icon(
                key: const ValueKey('renew-reject'),
                onPressed: _busy != null ? null : _reject,
                icon: Icon(LucideIcons.circleX300, size: 17, color: AppColors.error),
                label: Text(tl('رفض'), style: TextStyle(color: AppColors.error)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: AppColors.dangerSoftBorder),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                ),
              ),
            ),
          ),
        ]),
      ],
      if (widget.onOpenSubscriber != null && widget.readOnlyCompany == null) ...[
        const SizedBox(height: Sp.xs),
        TextButton.icon(
          key: const ValueKey('renew-open-subscriber'),
          onPressed: widget.onOpenSubscriber,
          icon: const Icon(LucideIcons.userRound300, size: 17),
          label: Text(r.status == 'accepted' ? (r.isDebt ? tl('صفحة المشترك — للتسديد') : tl('صفحة المشترك — للتجديد')) : tl('صفحة المشترك')),
        ),
      ],
    ]);
  }
}

/// سبب الرفض: أسبابٌ جاهزة أو نصّ (اختياريّ) ⇒ النصّ ('' = بلا سبب)، أو null إن أُلغي.
Future<String?> showRenewRejectSheet(BuildContext context, String name, {List<String> reasons = renewRejectReasons}) {
  return showAppSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RejectSheet(name: name, reasons: reasons),
  );
}

class _RejectSheet extends StatefulWidget {
  const _RejectSheet({required this.name, this.reasons = renewRejectReasons});
  final String name;
  final List<String> reasons;

  @override
  State<_RejectSheet> createState() => _RejectSheetState();
}

class _RejectSheetState extends State<_RejectSheet> {
  String? _preset;
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.circleX300,
        title: tl('رفض طلب {0}', [widget.name]),
        subtitle: tl('يصله السبب في تطبيقه — ويمكنه الطلب من جديد'),
        tint: AppColors.error,
        tintBg: AppColors.dangerSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          for (final r in widget.reasons)
            ChoiceChip(
              label: Text(tl(r)),
              selected: _preset == r && _text.text.trim().isEmpty,
              onSelected: (_) => setState(() {
                _preset = r;
                _text.clear();
              }),
            ),
        ]),
        const SizedBox(height: Sp.md),
        TextField(
          controller: _text,
          maxLength: 200,
          maxLines: 3,
          minLines: 2,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: tl('أو اكتب السبب (اختياريّ)')),
        ),
      ]),
      footer: SheetFooterBar(
        label: tl('رفض الطلب'),
        icon: LucideIcons.circleX300,
        color: AppColors.errorFill,
        onPressed: () => Navigator.of(context).pop(_text.text.trim().isNotEmpty ? _text.text.trim() : (_preset ?? '')),
      ),
    );
  }
}

/// صفحة المشترك من الطلب (للتجديد) — بيوزره كإشعار المشترك نفسه.
/// [companyKey] («كل الشركات»، ١١ ديسمبر — الدفعة د): طلب شركةٍ غير المفتوحة ⇒ صفّ مشتركه من قائمة **شركته** (بمفتاحها — فتفعيله
/// وتسديده من صفحته لها)، لا من قائمة المفتوحة (الرقم نفسه فيها مشتركٌ آخر).
Future<void> openRenewSubscriber(BuildContext context, RenewRequest r, {String? companyKey}) async {
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final Subscriber? sub;
  if (companyKey != null) {
    Subscriber? row;
    try {
      row = await MergedOps.refetch(
          Subscriber.fromJson({'idx': r.subscriberIdx, 'username': r.username ?? ''}).withCompany(companyKey),
          fresh: false);
    } catch (_) {
      row = null;
    }
    sub = row;
  } else {
    sub = await NotificationRouter.findSubscriber(r.username ?? r.subscriberIdx);
  }
  if (sub == null) {
    messenger?.showSnackBar(SnackBar(content: Text(tl('تعذّر إيجاد المشترك الآن — ابحث عنه من «المشتركين»'))));
    return;
  }
  if (companyKey != null) {
    // صفّ شركةٍ بمفتاحها: الاختيار المسبق بمفتاحها (رقم المشترك يتكرّر بين الشركات) — يظهر حين يعلن خادمها «استلمته» من هنا وحده
    TransferPay.hint(sub.idx, PaidVia.fromRequest(r.payMethod), companyKey: companyKey);
    try {
      await nav.push(MaterialPageRoute(builder: (_) => SubscriberDetailScreen(sub: sub!)));
    } finally {
      TransferPay.clearHint(sub.idx, companyKey: companyKey);
    }
    return;
  }
  // «الحوالات» (٢٣ نوفمبر): حوّل بزين كاش/ماستر/غيرهما ⇒ شيت التفعيل/التسديد من صفحته يختار طريقته مسبقاً (يغيّرها الوكيل إن لزم)
  TransferPay.hint(sub.idx, PaidVia.fromRequest(r.payMethod));
  try {
    await nav.push(MaterialPageRoute(builder: (_) => SubscriberDetailScreen(sub: sub!)));
  } finally {
    TransferPay.clearHint(sub.idx);
  }
}

/// النافذة السريعة (الجرس والإشعار): الطلب كاملاً — الصورة والإجراءات — بلا مغادرة الشاشة. بعد الرفض/«تمّ التفعيل» تُغلق،
/// وبعد «قبول» تبقى (التالي: صفحته للتجديد). [openCompany]: طلب الشركة المفتوحة صراحةً ([RenewRequestDetails.openCompany]).
Future<void> showRenewRequestSheet(BuildContext context, RenewRequest request,
    {String? readOnlyCompany, bool openCompany = false, String? companyKey}) {
  return showAppSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => DesignSheet(
      header: SheetHeaderBar(
        icon: request.isDebt ? LucideIcons.wallet300 : request.isCredit ? LucideIcons.handCoins300 : LucideIcons.inbox300,
        title: request.isDebt ? tl('طلب تسديد دين') : request.isCredit ? tl('طلب تفعيل بالآجل') : tl('طلب تجديد اشتراك'),
        subtitle: request.isCredit ? tl('بلا تحويل — اقبل وفعّله بالآجل، يُبلَّغ المشترك فوراً') : tl('راجع صورة التحويل ثمّ اقبل — يُبلَّغ المشترك فوراً'),
        onClose: () => Navigator.of(ctx).pop(),
      ),
      body: RenewRequestDetails(
        request: request,
        imageHeight: 300,
        readOnlyCompany: readOnlyCompany,
        openCompany: openCompany,
        companyKey: companyKey,
        onChanged: (r, action) {
          if (action != 'accept' && Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
        },
        onOpenSubscriber: () {
          final nav = Navigator.of(ctx);
          nav.pop();
          unawaited(openRenewSubscriber(nav.context, request, companyKey: companyKey));
        },
      ),
    ),
  );
}

/// نقر إشعار «طلب تجديد اشتراك» (FCM أو الحاسبة أو صندوق الإشعارات) ⇒ الطلب نفسه بنافذته؛ غيره false.
Future<bool> openRenewRequestPush(NavigatorState nav, Map<String, String> data) async {
  if (data['type'] != 'renew_request') return false;
  await RenewRequestsState.ensureFresh(force: true);
  final id = int.tryParse(data['request_id'] ?? '');
  RenewRequest? hit;
  for (final r in RenewRequestsState.gate.value?.items ?? const <RenewRequest>[]) {
    if (r.id == id) {
      hit = r;
      break;
    }
  }
  if (!nav.mounted) return true;
  if (hit != null) {
    // الإشعار لشركته المفتوحة (الموجِّه يبدّل لها أوّلاً — CompanyPush) ⇒ الطلب لها صراحةً
    await showRenewRequestSheet(nav.context, hit, openCompany: true);
  } else {
    // لم يعد مفتوحاً (قُبل وفُعّل/رُفض) أو بلا صلاحيّة ⇒ القائمة تقول حاله — قائمة المفتوحة مثبَّتةً لها، والشريط كما هو (لا
    // يُعاد توجيه قسمٍ مفتوحٍ تحت الإشعار ولا شيت كتابته)
    await nav.push(MaterialPageRoute(builder: (_) => RenewRequestsScreen.mergedPage(openCompany: true)));
  }
  return true;
}

/// «الكلّ» من الجرس: طلبات الشركة المفتوحة التي يعرضها الجرس، مثبَّتةً لها ([MergedSection.openCompany]) — لا مختارة الشريط،
/// ولا يتبدّل الشريط (٩ نوفمبر — مراجعة 179: تبديله كان يعيد توجيه قسمٍ مفتوحٍ تحت الجرس وشيت كتابته).
Future<void> _openAllRenew(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => RenewRequestsScreen.mergedPage(openCompany: true)));

/// قسم «طلبات التجديد» في صندوق الإشعارات — يظهر حين يوجد طلبٌ مفتوح وحده (المالك: «في حال اكو طلب يظهر بالجرس»).
class RenewInboxSection extends StatelessWidget {
  const RenewInboxSection({super.key, this.max = 5});
  final int max;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<RenewSnapshot?>(
      valueListenable: RenewRequestsState.gate,
      builder: (context, snap, _) {
        if (snap == null || !snap.on || snap.items.isEmpty) return const SizedBox.shrink();
        final items = snap.items;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.sm),
            child: Row(children: [
              Icon(LucideIcons.inbox300, size: 18, color: AppColors.warning),
              const SizedBox(width: Sp.sm),
              Text(tl('طلبات التجديد'), style: AppType.bodyBold(color: AppColors.textHi)),
              const SizedBox(width: Sp.sm),
              if (snap.pending > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.pill)),
                  child: Text('${snap.pending}', style: AppType.microBold(color: AppColors.warningOnSoft)),
                ),
              const Spacer(),
              TextButton(
                key: const ValueKey('renew-inbox-all'),
                onPressed: () => unawaited(_openAllRenew(context)),
                child: Text(tl('الكلّ')),
              ),
            ]),
          ),
          for (final r in items.take(max)) ...[
            RenewRequestTile(request: r, onTap: () => showRenewRequestSheet(context, r, openCompany: true)),
            const SizedBox(height: Sp.sm),
          ],
          if (items.length > max)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => unawaited(_openAllRenew(context)),
                child: Text(tl('و{0} غيرها…', [items.length - max])),
              ),
            ),
          const SizedBox(height: Sp.md),
        ]);
      },
    );
  }
}
