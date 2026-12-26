import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/cards_api.dart' show CardsState;
import '../../api/company_route.dart';
import '../../api/debt_cutoff_manual_api.dart' show DcmMode;
import '../../api/debt_due_api.dart' show DebtDueApi, dueDayLabel;
import '../../api/receipt_facts.dart';
import '../../api/renew_requests_api.dart';
import '../../api/op_notes_api.dart';
import '../../widgets/op_note_widgets.dart';
import '../../api/self_deposit_api.dart' show SelfDepositState;
import '../../services/merged_bell.dart';
import '../../services/merged_text.dart' show MergedTr;
import '../../services/permissions_service.dart' show Perms;
import '../../services/subscriber_events.dart';
import '../../widgets/merged_section.dart' show MergedSection;
import '../topup/topup_screen.dart' show TopupScreen, topupCardLock;
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/print_feedback.dart';
import '../../models/merged_company.dart';
import '../../models/subscriber.dart';
import '../../services/merged_mode.dart';
import '../../services/notification_router.dart';
import '../../services/print_output.dart' show PrintResult;
import '../../services/receipt_pdf.dart' show ReceiptPay;
import '../../services/receipt_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../subscribers/sheets/debt_due_section.dart';
import '../subscribers/subscriber_detail_screen.dart';
import 'renew_requests_screen.dart';
import '../../services/transfer_pay.dart';
import '../../services/employee_visibility.dart';
import '../../widgets/company_tag.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «طلبات التفعيل» (٤ نوفمبر — المالك): بطاقة الطلب، صورة التحويل (تكبيرٌ بملء الشاشة)، النافذة السريعة (من الجرس والإشعار)،
/// وقسمها في صندوق الإشعارات (حين يوجد طلبٌ وحده — المالك: «في حال اكو طلب يظهر بالجرس»).

String renewMonthsLabel(int? n) => n == 1 ? tl('شهر') : n == 2 ? tl('شهرين') : (n == null ? '' : tl('{0} أشهر', [n]));

/// «موعد التسديد بالآجل» (١٤ ديسمبر): «يوم» · «يومين» · «3 أيام» · «أسبوع» · «10 أيام» · «أسبوعين» · «شهر».
String renewDueLabel(int d) => switch (d) { 7 => tl('أسبوع'), 14 => tl('أسبوعين'), 30 => tl('شهر'), _ => arDays(d) };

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
  const RenewRequestTile({super.key, required this.request, required this.onTap, this.companyTag});
  final RenewRequest request;
  final VoidCallback onTap;

  /// «كل الشركات» بالجرس (٢٦ ديسمبر): شارة شركة الطلب تحت وقته — حين يجمع القسم أكثر من شركة.
  final Widget? companyTag;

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
                if (companyTag != null) Padding(padding: const EdgeInsets.only(top: 2), child: companyTag!),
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
    this.routedExec = false,
  });
  final RenewRequest request;

  /// «كل الشركات» (٢٦ ديسمبر): خادم شركة الطلب ([companyKey]) يعلن «تفعيل الآن» / «تسديد الآن» لطلبها الموجَّه (renew-settings.exec
  /// بقراءتها الموجَّهة) ⇒ الفحص والتنفيذ لها بمفتاحها. false (والمفتوحة لا تقرؤه): كما كان.
  final bool routedExec;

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

  // ── «تفعيل الآن» (١٣ ديسمبر — server/renewExec.js): الفحص ثمّ التنفيذ من الطلب ──
  RenewCheck? _check;
  String? _checkError;
  bool _checking = false;
  int _checkGen = 0;

  /// الميزة لا تخصّ هذا الطلب الآن (المفتاح أُطفئ بعد القراءة، شركةٌ غير مدعومة، «كل الصفحات») ⇒ الأزرار كما كانت.
  bool _execNA = false;

  /// نتيجة آخر تنفيذ، والفحص الذي نُفّذ به (يقول كيف سُجّل).
  RenewExecResult? _exec;
  String? _execMsg;
  RenewCheck? _execBy;

  /// «كل الشركات» (٢٦ ديسمبر): ومعها ما يقول «التنفيذ من هنا غير مفتوحٍ لهذه الشركة الآن» — مفتاحا التوجيه مطفآن، أو شركةٌ لا يُوجَّه
  /// لها التنفيذ (المُضافة) — فتعود الأزرار كما كانت.
  static const _naCodes = {
    'EXEC_OFF', 'EXEC_UNSUPPORTED', 'EXEC_MERGED_EMPLOYEE', 'RX_ROUTED_OFF', 'RENEW_ROUTED_OFF', 'FX_ROUTED_OFF', CompanyRouteCodes.notAllowed, //
  };

  // «موعد التسديد» (١٤ ديسمبر — المالك: «لازم نكمل كلشي حبي»): طلبٌ «بالآجل» يُفعَّل ديناً ⇒ موعده و«إن لم يسدّد بالموعد» كنافذة التجديد
  // تحت لوحة الفحص، وسطره بالتأكيد، ويُضبط بعد نجاح التنفيذ وحده (تعذّره سطر متابعة — التفعيل تمّ). [_dueSaved] تاريخه للوصل.
  DebtDueController? _dueCtl;
  String? _dueSaved;
  DebtDueController _dueFor(RenewRequest r) {
    final key = widget.companyKey;
    // «كل الشركات» (٢٦ ديسمبر): طلب شركةٍ غير المفتوحة ⇒ موعده يُقرأ ويُضبط لشركته بمفتاحها ([MergedOps] — الخادم يربط الضبط بنافذة
    // مشتركه)، لشركةٍ تعطي الإيقاف وحدها؛ وكتابتها الموجَّهة مطفأة ⇒ لا قسم (DueInfo.fromBody). المفتوحة كما كانت حرفاً.
    final row = key == null ? null : Subscriber.fromJson({'idx': r.subscriberIdx, 'username': r.username ?? ''}).withCompany(key);
    final p = key == null ? null : MergedMode.companyOf(key)?.provider;
    final served = key == null || p == MergedProvider.sas4 || p == MergedProvider.earthlink || p == MergedProvider.kit;
    return _dueCtl ??= DebtDueController(
      idx: r.subscriberIdx,
      username: r.username ?? '',
      enabled: widget.readOnlyCompany == null && served,
      fetch: row == null ? null : () => MergedOps.run(row, () => DebtDueApi.forSub(idx: row.idx, username: row.username)),
      send: row == null
          ? null
          : ({idx, required username, required dueDate, required mode, name}) =>
              MergedOps.write(row, () => DebtDueApi.set(idx: idx, username: username, dueDate: dueDate, mode: mode, name: name)),
      // «موعد التسديد بالآجل» (١٤ ديسمبر): ما اختاره المشترك مختارٌ سلفاً (null ⇒ «بلا موعد» كما كان)
      initialDays: r.isCredit ? r.dueDays : null,
    );
  }
  bool _dueApplies(RenewCheck? c) => c != null && !c.isDebt && c.payType == 'non-cash';

  /// مفتاح الصفحة (renew-settings exec) + طلبٌ تُحسم قراراته من هنا — للمفتوحة بإعدادها، ولشركةٍ أخرى بـ«كل الشركات» (٢٦ ديسمبر)
  /// بإعلان خادمها هي ([RenewRequestDetails.routedExec])؛ ولا للعرض.
  bool get _execOn =>
      widget.readOnlyCompany == null &&
      !_execNA &&
      (widget.companyKey == null ? RenewRequestsState.gate.value?.access.exec == true : widget.routedExec);

  /// بشركة الطلب صراحةً كبقيّة القرارات ([_act]).
  Future<T> _route<T>(Future<T> Function() f) {
    final key = widget.companyKey;
    return widget.openCompany ? CompanyRoute.runOpen(f) : key != null ? CompanyRoute.pin(key, f) : f();
  }

  // «ملاحظة العمليّة» (١٩ ديسمبر): ملاحظتك على هذا التفعيل — وملاحظة المشترك من طلبه ينقلها الخادم وحده. حالها لشركة الطلب نفسها
  // (المفتوحة، أو شركته بمفتاحها في «كل الشركات»).
  final _opNoteCtl = TextEditingController();
  bool _opOn = false;
  Future<void> _loadOpNotes() async {
    final on = await OpNotesApi.status(key: widget.companyKey);
    if (mounted && on != _opOn) setState(() => _opOn = on);
  }

  @override
  void initState() {
    super.initState();
    if (_execOn && _r.isOpen) {
      _checking = true;
      unawaited(_runCheck(quiet: true));
      unawaited(_loadOpNotes());
    }
  }

  @override
  void dispose() {
    _dueCtl?.dispose();
    _opNoteCtl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant RenewRequestDetails old) {
    super.didUpdateWidget(old);
    if (old.request != widget.request) {
      final other = old.request.id != widget.request.id;
      _r = widget.request;
      if (other) {
        _checkGen++;
        _check = null;
        _checkError = null;
        _checking = false;
        _execNA = false;
        _exec = null;
        _execMsg = null;
        _execBy = null;
        _dueCtl?.dispose();
        _dueCtl = null;
        _dueSaved = null;
        if (_execOn && _r.isOpen) {
          _checking = true;
          unawaited(_runCheck(quiet: true));
        }
      }
    }
  }

  /// فحص الخادم الطازج (قراءةٌ وحدها). [quiet]: من initState/didUpdateWidget (الحال مضبوطٌ قبلها، بلا setState).
  Future<void> _runCheck({bool quiet = false}) async {
    final gen = ++_checkGen;
    if (!quiet) {
      setState(() {
        _checking = true;
        _checkError = null;
      });
    }
    final res = await _route(() => RenewRequestsApi.precheck(_r.id));
    if (!mounted || gen != _checkGen) return;
    setState(() {
      _checking = false;
      if (res.request != null) _r = res.request!;
      _check = res.check;
      if (_dueApplies(res.check) && res.check!.canRun) _dueFor(_r).ensureLoaded();
      if (res.check == null && _naCodes.contains(res.code)) {
        _execNA = true;
        _checkError = null;
      } else {
        _checkError = res.check == null ? (res.message ?? tl('تعذّر الفحص الآن — أعد المحاولة')) : null;
      }
    });
  }

  String _viaWord(String? via) => switch (via) {
        'zaincash' => tl('زين كاش'),
        'master' => tl('ماستر'),
        _ => tl('حوالة'),
      };

  /// كيف يُسجَّل — سطرٌ في التأكيد والنتيجة.
  String _payWord(RenewCheck c) {
    if (c.isDebt) {
      return c.payVia != null && c.payVia != 'cash' ? tl('تسديد — {0} (بالحوالات)', [_viaWord(c.payVia)]) : tl('تسديد نقدي');
    }
    if (c.payType == 'non-cash') return tl('دينٌ عليه (بالآجل)');
    return c.payVia != null && c.payVia != 'cash' ? tl('نقدي — {0} (بالحوالات)', [_viaWord(c.payVia)]) : tl('نقدي');
  }

  String _iqd(num n) => iso('$kCurrencyCode ${formatIQD(n)}');

  Future<bool?> _confirmExec(RenewCheck c) {
    final rows = <(String, String)>[];
    if (c.isDebt) {
      if (c.amount != null) rows.add((tl('المبلغ'), _iqd(c.amount!)));
      if (c.debtNow != null && c.amount != null) {
        rows.add((
          tl('دينه الآن'),
          c.payAll || c.debtNow! <= c.amount! ? tl('{0} — يُسدَّد كاملاً', [_iqd(c.debtNow!)]) : tl('{0} — يبقى {1}', [_iqd(c.debtNow!), _iqd(c.debtNow! - c.amount!)]),
        ));
      }
      rows.add((tl('التسجيل'), _payWord(c)));
    } else {
      final n = c.remaining ?? 1;
      rows.add((tl('الباقة'), isoJoin([_r.packageName ?? tl('باقته'), renewMonthsLabel(n)], ' · ')));
      rows.add((tl('الدفع'), _payWord(c)));
      final due = _dueApplies(c) ? _dueCtl : null;
      if (due != null && due.usable && due.hasDue) {
        rows.add((tl('موعد التسديد'), '${dueDayLabel(due.dueDate)} · ${due.mode == DcmMode.remind ? tl('تذكير فقط') : tl('يُوقَف')}'));
      }
      if (c.price != null) rows.add((tl('المبلغ'), n > 1 ? tl('{0} ({1} للشهر)', [_iqd(c.price! * n), _iqd(c.price!)]) : _iqd(c.price!)));
      if (c.creditFee != null) rows.add((tl('زيادة الآجل'), n > 1 ? tl('{0} للشهر', [_iqd(c.creditFee!)]) : _iqd(c.creditFee!)));
      if (c.method == 'card') {
        rows.add((tl('الطريقة'), c.cardsAvailable != null ? tl('كارتٌ من مخزونك — متوفّر {0}', [c.cardsAvailable]) : tl('كارتٌ من مخزونك')));
      } else if (c.need != null && c.balance != null) {
        final word = c.method == 'deposit' ? tl('من رصيد الإيداع') : tl('من رصيدك');
        rows.add((
          word,
          c.balance! >= c.need!
              ? tl('{0} — يبقى {1}', [_iqd(c.need!), _iqd(c.balance! - c.need!)])
              : tl('{0} — رصيدك {1} لا يكفي', [_iqd(c.need!), _iqd(c.balance!)]),
        ));
      } else {
        rows.add((tl('الطريقة'), c.method == 'deposit' ? tl('رصيد الإيداع') : tl('من رصيدك')));
      }
    }
    // «كل الشركات»: تأكيد المال يسمّي شركة الطلب التي يُنفَّذ فيها (المفتوحة بلا السطر — كما كان)
    final coName = MergedMode.rowCompanyName(widget.companyKey);
    if (widget.companyKey != null && coName != null) rows.insert(0, (tl('الشركة'), coName));
    final title = c.isDebt ? tl('تسديد دين {0} الآن؟', [_r.title]) : tl('تفعيل {0} الآن؟', [_r.title]);
    final yes = c.isDebt ? tl('نعم، سدّد الآن') : (c.force ? tl('نعم، فعّل رغم ذلك') : tl('نعم، فعّل الآن'));
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('renew-exec-confirm'),
        title: Text(title, style: AppType.sheetTitle(color: AppColors.textHi)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 84, child: Text(k, style: AppType.label(color: AppColors.textMid))),
                  Expanded(child: Text(v, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600))),
                ]),
              ),
            if (c.force) ...[
              const SizedBox(height: 2),
              Text(tl('الرصيد لا يكفي حسب الفحص — إن رفضه الساس فلا يُخصم شيء.'), style: AppType.micro(color: AppColors.warningOnSoft)),
            ],
            if (!c.isDebt && (c.remaining ?? 1) > 1) ...[
              const SizedBox(height: 2),
              Text(tl('شهرٌ بعد شهر — ويقف إن لم يتقدّم الانتهاء.'), style: AppType.micro(color: AppColors.textMid)),
            ],
            const SizedBox(height: 4),
            Text(c.isDebt ? tl('يُبلَّغ المشترك بعد نجاح التسديد وحده.') : tl('يُبلَّغ المشترك بعد نجاح التفعيل وحده.'),
                style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tl('رجوع'))),
          FilledButton(key: const ValueKey('renew-exec-yes'), onPressed: () => Navigator.of(ctx).pop(true), child: Text(yes)),
        ],
      ),
    );
  }

  Future<void> _execute() async {
    final c = _check;
    if (c == null || !c.canRun || _busy != null) return;
    final ok = await _confirmExec(c);
    if (ok != true || !mounted) return;
    setState(() => _busy = 'exec');
    final res = await _route(() => RenewRequestsApi.execute(_r.id, c.expect!, force: c.force,
        opNote: c.isDebt ? null : OpNotesApi.bodyNote(_opNoteCtl.text, on: _opOn)));
    if (!mounted) return;
    final result = res.result;
    setState(() {
      _busy = null;
      if (res.request != null) _r = res.request!;
      if (result != null) {
        _exec = result;
        _execMsg = res.message ?? result.message;
        _execBy = c;
        _check = null;
        _checkError = null;
      } else if (res.check != null) {
        // ردّه الخادم قبل أيّ نداء مال بفحصٍ جديد (تغيّر شيءٌ، «رغم ذلك» مطلوب، محجوب) ⇒ السطور الجديدة
        _check = res.check;
        _checkError = null;
      }
    });
    if (result != null && result.touched) {
      // تغيّر المشترك (أو قد يكون): القوائم والانتهاء والدين من جديد، وعدد الكارتات لم يعد مضموناً
      SubscriberEvents.notifyChange();
      // عدد كارتات المفتوحة وحدها (شارة الجلسة) — كارت شركةٍ أخرى لا يمسّها
      if (c.method == 'card' && widget.companyKey == null) CardsState.invalidate();
    }
    // جرس المفتوحة لها وحدها — تنفيذ طلب شركةٍ أخرى يُقرأ في جرس «كل الشركات» ([MergedBell]) كقراراته ([_act])
    if (widget.companyKey == null) {
      unawaited(RenewRequestsState.ensureFresh(force: true));
    } else {
      unawaited(MergedBell.ensureFresh(force: true));
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (result == null) {
      messenger?.showSnackBar(SnackBar(
        content: Text(res.message ?? tl('تعذّر الآن — حاول مرّة ثانية')),
        backgroundColor: res.check != null ? AppColors.brand : AppColors.errorFill,
      ));
      if (res.check == null && _naCodes.contains(res.code)) setState(() => _execNA = true);
      return;
    }
    if (result.applied || result.partial) {
      // «موعد التسديد» بعد نجاح التنفيذ وحده (طلبٌ «بالآجل»): تعذّره سطر متابعة — التفعيل تمّ
      final dueCtl = _dueApplies(c) ? _dueCtl : null;
      if (dueCtl != null) {
        final d = await dueCtl.commit(hasDebt: true, name: _r.title);
        if (!mounted) return;
        _dueSaved = d.saved ? d.date : null;
        final f = d.follow;
        if (f != null) messenger?.showSnackBar(SnackBar(key: const ValueKey('renew-exec-due-follow'), content: Text(f.text), duration: f.duration));
      }
      widget.onChanged?.call(_r, 'executed');
      if (result.applied) {
        messenger?.showSnackBar(SnackBar(content: Text(_execMsg ?? tl('تمّ — وأُبلغ المشترك')), backgroundColor: AppColors.brand));
      }
    } else if (result.status == 'failed' || result.status == 'skipped') {
      // لم يُنفَّذ — فحصٌ جديد تحت النتيجة (قد يعود الزرّ بعد سببٍ تغيّر)
      unawaited(_runCheck());
    }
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
    // جرس المفتوحة لها وحدها — قرارٌ على طلب شركةٍ أخرى لا يكتب عدّادها فوقه؛ وهو يُقرأ في جرس «كل الشركات» ([MergedBell])
    if (key == null) {
      unawaited(RenewRequestsState.ensureFresh(force: true));
    } else {
      unawaited(MergedBell.ensureFresh(force: true));
    }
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

  /// «الوصل» بعد التنفيذ (١٣ ديسمبر — المالك: «اي سوي الوصل بعد التفعيل وياه»): وصل التفعيل/التسديد نفسه (يُؤرشف كالعادة) بالانتهاء
  /// الجديد والرصيد كما ردّهما الخادم ([RenewExecResult.facts]). المشترك من القائمة (اسمه وهاتفه)، وإلّا بيانات الطلب. عدّة أشهر نُفّذت معاً ⇒
  /// وصلٌ واحد بمجموعها («الباقة · 3 أشهر»).
  Future<void> _printReceipt() async {
    final ex = _exec;
    final by = _execBy;
    if (ex == null || by == null || _busy != null) return;
    setState(() => _busy = 'receipt');
    try {
      Subscriber? found;
      try {
        found = await _route(() => NotificationRouter.findSubscriber(_r.username ?? _r.subscriberIdx));
      } catch (_) {
        found = null;
      }
      final sub = found != null && found.idx == _r.subscriberIdx
          ? found
          : Subscriber.fromJson({'idx': _r.subscriberIdx, 'username': _r.username ?? '', 'firstname': _r.name ?? ''});
      final facts = ex.facts;
      // حقائق الخادم بمفتاح شركة الصفّ (الوصل يقرؤها به) — تُلتقط لحظة الطباعة فلا تشيخ (مهلتها دقيقتان)
      if (facts != null) await CompanyRoute.pin(sub.companyKey, () async => ReceiptFacts.capture(sub.idx ?? _r.subscriberIdx, {'data': facts}));
      final PrintResult printed;
      if (by.isDebt) {
        printed = await _route(() => ReceiptService.printDebtPayment(sub: sub, paid: ex.paid ?? by.amount ?? _r.amount ?? 0));
      } else {
        // ما نُفّذ الآن من أشهر الطلب (الجزئيّ قبله لا يُعاد)
        final applied = (ex.done ?? 0) - (by.done ?? 0);
        final n = applied > 0 ? applied : (by.remaining ?? 1);
        final unit = by.price ?? _r.unitPrice ?? 0;
        final pkg = (_r.packageName ?? '').trim();
        printed = await _route(() => ReceiptService.printActivation(
              sub: sub,
              price: unit * n,
              pay: by.payType == 'non-cash' ? ReceiptPay.credit : ReceiptPay.cash,
              // عدّة أشهر: اسمٌ بمدّته (لا اسم الباقة المخصّص برقمها — يُسقط المدّة)
              packageName: n > 1 ? '${pkg.isEmpty ? tl('باقته') : pkg} · ${renewMonthsLabel(n)}' : (pkg.isEmpty ? null : pkg),
              packageId: n > 1 ? null : int.tryParse(_r.packageId ?? ''),
              creditFee: by.creditFee != null ? by.creditFee! * n : null,
              // «موعد التسديد» (بند 36): ما حُفظ بعد التنفيذ لطلبٍ «بالآجل»
              dueDate: _dueSaved,
            ));
      }
      if (mounted) await showPrintResult(context, printed);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ── «تفعيل الآن»: اللوحة والأزرار ──

  /// الزرّ ظاهر: فحصٌ سليم لطلبٍ مفتوح، ولا نتيجة «لم يتأكّد» قبله.
  bool get _runnable => _execOn && !_checking && _check?.canRun == true && _exec?.unknown != true;

  Widget _execLine(String level, String text) {
    final warn = level == 'warn';
    final color = warn ? AppColors.warningOnSoft : (level == 'ok' ? AppColors.success : AppColors.textMid);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(warn ? LucideIcons.triangleAlert300 : (level == 'ok' ? LucideIcons.circleCheck300 : LucideIcons.info300), size: 15, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(renewAiText(text),
              style: AppType.label(color: warn ? color : AppColors.textBody)
                  .copyWith(height: 1.5, fontWeight: warn ? FontWeight.w600 : FontWeight.w400)),
        ),
      ]),
    );
  }

  Widget _execPanel({
    required Key key,
    required String title,
    IconData icon = LucideIcons.shieldCheck300,
    Color? bg,
    required List<Widget> lines,
    List<Widget> actions = const [],
  }) =>
      Container(
        key: key,
        width: double.infinity,
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(color: bg ?? AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 14, color: AppColors.textMid),
            const SizedBox(width: 4),
            Flexible(child: Text(title, style: AppType.micro(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 2),
          ...lines,
          if (actions.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: actions),
          ],
        ]),
      );

  Widget _execAction(Key key, String label, IconData icon, VoidCallback? onTap) => TextButton.icon(
        key: key,
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(label),
        style: TextButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: Sp.sm)),
      );

  /// «أعد الفحص» — بعد «لم يتأكّد» تُطوى النتيجة ويقول الخادم الحال من يوميّته.
  Widget _recheck({bool clearResult = false}) => _execAction(
        const ValueKey('renew-exec-recheck'),
        tl('أعد الفحص'),
        LucideIcons.refreshCw300,
        _busy != null || _checking
            ? null
            : () {
                if (clearResult) setState(() => _exec = null);
                unawaited(_runCheck());
              },
      );

  /// «اشحن رصيدك»: بطاقة «شحن رصيد الصفحة» نفسها حين تظهر للصفحة (مفتوحة غير مقفلة) — ثمّ فحصٌ جديد.
  bool get _topupOn {
    final g = SelfDepositState.gate.value;
    return SelfDepositState.visible && g != null && topupCardLock(g) == null;
  }

  Future<void> _openTopup() async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MergedSection.openOnly(title: tl('شحن رصيد الصفحة'), reason: 'merged.reason_topup'.trm(), child: const TopupScreen())));
    if (mounted && _r.isOpen) unawaited(_runCheck());
  }

  Widget _resultPanel(RenewExecResult ex) {
    final debt = _r.isDebt;
    final msg = _execMsg ?? ex.message;
    if (ex.applied) {
      final by = _execBy;
      return _execPanel(
        key: const ValueKey('renew-exec-done'),
        title: tl('تمّ التنفيذ'),
        icon: LucideIcons.circleCheck300,
        bg: AppColors.successSoftBg,
        lines: [
          _execLine('ok', msg ?? (debt ? tl('سُدِّد وأُبلغ المشترك') : tl('فُعّل وأُبلغ المشترك'))),
          if (by != null) _execLine('ok', tl('سُجّل: {0}', [_payWord(by)])),
        ],
      );
    }
    if (ex.partial) {
      return _execPanel(
        key: const ValueKey('renew-exec-partial'),
        title: tl('نُفّذ جزءٌ من الطلب'),
        icon: LucideIcons.circleAlert300,
        bg: AppColors.warningSoftBg,
        lines: [_execLine('warn', msg ?? tl('فُعّل بعض الأشهر — فعّل الباقي قرب انتهاء الشهر الحاليّ'))],
      );
    }
    if (ex.unknown) {
      return _execPanel(
        key: const ValueKey('renew-exec-unknown'),
        title: debt ? tl('لم يتأكّد التسديد') : tl('لم يتأكّد التفعيل'),
        icon: LucideIcons.triangleAlert300,
        bg: AppColors.warningSoftBg,
        lines: [
          _execLine('warn', msg ?? tl('لم تردّ الشركة ردّاً واضحاً — قد يكون نُفّذ وقد لا يكون')),
          _execLine(
              'info',
              debt
                  ? tl('افتح صفحة المشترك وتأكّد من دينه قبل أيّ إعادة — حتى لا يُسجَّل مرّتين')
                  : tl('افتح صفحة المشترك وتأكّد من تاريخ الانتهاء قبل أيّ إعادة — حتى لا يُخصم مرّتين')),
        ],
        actions: [if (_r.isOpen) _recheck(clearResult: true)],
      );
    }
    return _execPanel(
      key: ValueKey('renew-exec-${ex.status}'),
      title: tl('لم يُنفَّذ'),
      icon: LucideIcons.circleX300,
      bg: ex.status == 'failed' ? AppColors.dangerSoftBg : null,
      lines: [_execLine('warn', msg ?? tl('لم يُنفَّذ — لم يُخصم شيء'))],
    );
  }

  /// لوحة الفحص (ونتيجة آخر تنفيذ فوقها) — بعد صورة التحويل وفحصها.
  List<Widget> _execSection(RenewRequest r) {
    if (!_execOn) return const [];
    final out = <Widget>[];
    final ex = _exec;
    if (ex != null) out.addAll([const SizedBox(height: Sp.sm), _resultPanel(ex)]);
    if (!r.isOpen) return out;
    final debt = r.isDebt;
    if (_checking) {
      out.addAll([
        const SizedBox(height: Sp.sm),
        Row(key: const ValueKey('renew-exec-checking'), children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Sp.sm),
          Flexible(child: Text(debt ? tl('نفحص قبل التسديد…') : tl('نفحص قبل التفعيل…'), style: AppType.muted(color: AppColors.textMid))),
        ]),
      ]);
      return out;
    }
    // بعد «لم يتأكّد» لا فحص تلقائيّ — «أعد الفحص» بلوحته يطويها ويسأل الخادم
    if (ex != null && ex.unknown) return out;
    final title = debt ? tl('فحص قبل التسديد') : tl('فحص قبل التفعيل');
    final c = _check;
    if (c == null) {
      if (_checkError == null) return out;
      return out
        ..addAll([
          const SizedBox(height: Sp.sm),
          _execPanel(key: const ValueKey('renew-exec-error'), title: title, lines: [_execLine('warn', _checkError!)], actions: [_recheck()]),
        ]);
    }
    final actions = <Widget>[
      if (c.isBlocked && c.blockedCode != 'RENEW_STATE') _recheck(),
      if (c.canRun && c.force && !c.isDebt && c.method != 'deposit' && _topupOn)
        _execAction(const ValueKey('renew-exec-topup'), tl('اشحن رصيدك'), LucideIcons.wallet300, _busy != null ? null : _openTopup),
    ];
    return out
      ..addAll([
        const SizedBox(height: Sp.sm),
        _execPanel(
          key: ValueKey(c.isBlocked ? 'renew-exec-blocked' : 'renew-exec-check'),
          title: title,
          lines: [
            if (c.isBlocked) _execLine('warn', c.blockedMessage ?? tl('لا يُنفَّذ من الطلب الآن — من صفحة المشترك')),
            for (final l in c.lines) _execLine(l.level, l.text),
          ],
          actions: actions,
        ),
        // «موعد التسديد» لطلبٍ «بالآجل» يُفعَّل ديناً (١٤ ديسمبر) — قبل «تفعيل الآن»
        if (_dueApplies(c) && c.canRun) ...[
          const SizedBox(height: Sp.md),
          if (r.isCredit && r.dueDays != null) ...[
            Text(tl('اختاره المشترك: {0} من التفعيل — يمكنك تغييره', [renewDueLabel(r.dueDays!)]),
                key: const ValueKey('renew-exec-due-chosen'), style: AppType.micro(color: AppColors.brand).copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: Sp.xs),
          ],
          DebtDueSection(key: const ValueKey('renew-exec-due'), controller: _dueFor(r), enabled: _busy == null),
        ],
        // «ملاحظة العمليّة» (١٩ ديسمبر): على هذا التفعيل نفسه — قبل «تفعيل الآن»
        if (_opOn && c.canRun && !c.isDebt) ...[
          const SizedBox(height: Sp.md),
          OpNoteField(controller: _opNoteCtl, enabled: _busy == null),
        ],
      ]);
  }

  Widget _primaryButton(Key key, String label, IconData icon, VoidCallback? onTap, {bool busy = false}) => SizedBox(
        height: H.button,
        child: FilledButton.icon(
          key: key,
          onPressed: onTap,
          icon: busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
              : Icon(icon, size: 18),
          label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1)),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.brand,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
          ),
        ),
      );

  /// الأزرار: «تفعيل الآن» (أو «بالكارت» / «رغم ذلك» / «تسديد الآن») مكان «قبول» حين يصحّ الفحص؛ وإلّا كما كانت. «تمّ التفعيل»
  /// يصير «فعّلته بنفسي» مع الميزة (التفعيل من هنا هو الأصل).
  List<Widget> _actionButtons(RenewRequest r) {
    if (widget.readOnlyCompany != null) return const [];
    final exec = _execOn;
    // «الوصل» بعد «تمّ التنفيذ» أو الجزئيّ — الزرّ الأوّل
    // بلا سعرٍ معروف لا وصل (لا «0» على وصل) — التسديد بمدفوعه دائماً
    final by = _execBy;
    final receipt = exec && by != null && (_exec?.applied == true || _exec?.partial == true) && (by.isDebt || (by.price ?? _r.unitPrice ?? 0) > 0);
    Widget receiptButton() => _primaryButton(const ValueKey('renew-exec-receipt'), tl('الوصل'), LucideIcons.receipt300,
        _busy != null ? null : _printReceipt,
        busy: _busy == 'receipt');
    if (!r.isOpen) return receipt ? [receiptButton()] : const [];
    final c = _check;
    final out = <Widget>[];
    if (receipt) {
      out.add(receiptButton());
    } else if (_runnable) {
      final label = c!.isDebt
          ? tl('تسديد الآن')
          : c.force
              ? tl('تفعيل رغم ذلك')
              : c.method == 'card'
                  ? tl('تفعيل الآن بالكارت')
                  : tl('تفعيل الآن');
      // موظّفٌ بلا «تفعيل مشترك»/«تسديد دين»: الزرّ بمكانه مقفلاً (لا مخفيّاً) — والضغط يقول السبب
      final allowed = Perms.has(c.isDebt ? 'subscribers.pay_debt' : 'subscribers.activate');
      out.add(allowed
          ? _primaryButton(const ValueKey('renew-exec'), label, c.isDebt ? LucideIcons.wallet300 : LucideIcons.zap300,
              _busy != null ? null : _execute,
              busy: _busy == 'exec')
          : SizedBox(
              height: H.button,
              child: OutlinedButton.icon(
                key: const ValueKey('renew-exec-locked'),
                onPressed: () => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                  content: Text(c.isDebt ? tl('ليس لديك صلاحيّة «تسديد دين» — اطلبها من مديرك') : tl('ليس لديك صلاحيّة «تفعيل مشترك» — اطلبها من مديرك')),
                )),
                icon: Icon(LucideIcons.lock300, size: 17, color: AppColors.textMid),
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, style: TextStyle(color: AppColors.textMid))),
                style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button))),
              ),
            ));
    } else if (exec && _exec?.unknown == true && widget.onOpenSubscriber != null) {
      out.add(_primaryButton(const ValueKey('renew-exec-open-subscriber'), tl('صفحة المشترك'), LucideIcons.userRound300, widget.onOpenSubscriber));
    } else if (r.isPending && !(exec && _checking)) {
      out.add(_primaryButton(const ValueKey('renew-accept'), tl('قبول'), LucideIcons.check300, _busy != null ? null : () => _act('accept'),
          busy: _busy == 'accept'));
    }
    if (out.isNotEmpty) out.add(const SizedBox(height: Sp.sm));
    final doneLabel = exec ? (r.isDebt ? tl('سدّدته بنفسي') : tl('فعّلته بنفسي')) : (r.isDebt ? tl('تمّ التسديد') : tl('تمّ التفعيل'));
    out.add(Row(children: [
      Expanded(
        child: SizedBox(
          height: 46,
          child: OutlinedButton.icon(
            key: const ValueKey('renew-done'),
            onPressed: _busy != null ? null : _done,
            icon: const Icon(LucideIcons.circleCheck300, size: 17),
            // ٣٢٠ بخطّ ×١.٢: يصغر قليلاً ولا يُقصّ («فعّلته بنفسي» كاملةً)
            label: FittedBox(fit: BoxFit.scaleDown, child: Text(doneLabel, maxLines: 1)),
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
    ]));
    return out;
  }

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
      // «موعد التسديد بالآجل» (١٤ ديسمبر): ما اختاره المشترك — يُختار سلفاً بنافذة «تفعيل الآن» والوكيل يغيّره أو يشيله
      if (r.isCredit && r.dueDays != null) ...[
        const SizedBox(height: Sp.xs),
        Row(children: [
          Icon(LucideIcons.calendarClock300, size: 16, color: AppColors.brand),
          const SizedBox(width: Sp.xs),
          Expanded(
            child: Text(tl('اختار أن يسدّد خلال {0} من التفعيل', [renewDueLabel(r.dueDays!)]),
                key: ValueKey('renew-credit-due-${r.id}'),
                style: AppType.muted(color: AppColors.brand).copyWith(fontWeight: FontWeight.w600)),
          ),
        ]),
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
      ..._execSection(r),
      // «تفعيل الآن» يقول التالي بلوحته: الزرّ نفسه، أو نتيجته، أو «الباقي قرب الانتهاء» (طلبٌ محجوزٌ لا يُكشف تلقائيّاً)
      if (r.status == 'accepted' && !_runnable && _exec == null && !(_execOn && _check?.blockedCode == 'EXEC_PARTIAL_WAIT')) ...[
        const SizedBox(height: Sp.md),
        _note(AppColors.infoSoftBg, AppColors.info,
            r.isDebt
                ? tl('قبلته{0} — سجّل التسديد من صفحة المشترك («تسديد دين»)، ويُبلَّغ تلقائيّاً «تم تسديد دينك» بالمبلغ المسجَّل.', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])
                : r.isCredit
                    ? tl('قبلته{0} — فعّله بالآجل من صفحة المشترك، ويُبلَّغ تلقائيّاً «تم تفعيل اشتراكك بنجاح».', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])
                    : tl('قبلته{0} — جدّد اشتراكه من صفحة المشترك، ويُبلَّغ تلقائيّاً «تم تفعيل اشتراكك بنجاح».', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])),
      ],
      // نُفّذ الآن من هنا ⇒ لوحة «تمّ التنفيذ» تقوله (لا سطران بالمعنى نفسه)
      if (r.status == 'done' && _exec?.applied != true) ...[
        const SizedBox(height: Sp.md),
        _note(AppColors.successSoftBg, AppColors.success,
            r.isDebt
                ? (r.doneSource == 'detected'
                    ? tl('سُجّل تسديد{0} وأُبلغ تلقائيّاً', [r.paidAmount != null ? ' ${iso('$kCurrencyCode ${formatIQD(r.paidAmount!)}')}' : tl('ه')])
                    : r.doneSource == 'executed'
                        ? tl('سُدّد من الطلب{0} وأُبلغ المشترك', [r.paidAmount != null ? ' ${iso('$kCurrencyCode ${formatIQD(r.paidAmount!)}')}' : ''])
                        : tl('أُبلغ بالتسديد{0}', [r.decidedBy != null ? ' (${r.decidedBy})' : '']))
                : r.doneSource == 'detected'
                    ? tl('فُعّل اشتراكه وأُبلغ تلقائيّاً')
                    : r.doneSource == 'executed'
                        ? tl('فُعّل من الطلب وأُبلغ المشترك{0}', [r.decidedBy != null ? ' (${r.decidedBy})' : ''])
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
      ..._actionButtons(r),
      // «لم يتأكّد» ⇒ «صفحة المشترك» هي الزرّ الأوّل فوق — لا مرّتين
      if (widget.onOpenSubscriber != null && widget.readOnlyCompany == null && !(_execOn && r.isOpen && _exec?.unknown == true)) ...[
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
    {String? readOnlyCompany, bool openCompany = false, String? companyKey, bool routedExec = false}) {
  // «تفعيل الآن» ⇒ العنوان الفرعيّ يقول «فعّل/سدّد» لا «اقبل» — للمفتوحة بإعدادها، ولشركةٍ أخرى بإعلان خادمها ([routedExec])
  final exec = readOnlyCompany == null &&
      request.isOpen &&
      (companyKey == null ? RenewRequestsState.gate.value?.access.exec == true : routedExec);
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
        subtitle: exec
            ? (request.isCredit
                ? tl('بلا تحويل — فعّله بالآجل، يُبلَّغ المشترك فوراً')
                : request.isDebt
                    ? tl('راجع صورة التحويل ثمّ سدّد — يُبلَّغ المشترك فوراً')
                    : tl('راجع صورة التحويل ثمّ فعّل — يُبلَّغ المشترك فوراً'))
            : request.isCredit
                ? tl('بلا تحويل — اقبل وفعّله بالآجل، يُبلَّغ المشترك فوراً')
                : tl('راجع صورة التحويل ثمّ اقبل — يُبلَّغ المشترك فوراً'),
        onClose: () => Navigator.of(ctx).pop(),
      ),
      body: RenewRequestDetails(
        request: request,
        imageHeight: 300,
        readOnlyCompany: readOnlyCompany,
        openCompany: openCompany,
        companyKey: companyKey,
        routedExec: routedExec,
        onChanged: (r, action) {
          // «تفعيل الآن» يبقى مفتوحاً على نتيجته («تمّ التنفيذ» أو الجزئيّ) — التالي منه صفحة المشترك
          if (action != 'accept' && action != 'executed' && Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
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
/// [everyCompany] (٢٦ ديسمبر — الجرس يجمع طلبات أكثر من شركة): صفحة القسم بشريطها — تُختار منه الشركة هناك، والشريط لا يتبدّل
/// من هنا كذلك.
Future<void> _openAllRenew(BuildContext context, {bool everyCompany = false}) => Navigator.of(context)
    .push(MaterialPageRoute(builder: (_) => RenewRequestsScreen.mergedPage(openCompany: !everyCompany)));

/// قسم «طلبات التجديد» في صندوق الإشعارات — يظهر حين يوجد طلبٌ مفتوح وحده (المالك: «في حال اكو طلب يظهر بالجرس»).
///
/// «كل الشركات» (٢٦ ديسمبر — [MergedBell]): مع طلبات المفتوحة طلبات بقيّة شركاتك، كلّ صفٍّ بشارة شركته؛ والنقر يفتح الطلب داخل
/// شركته (قراره منها حين يقبله خادمها موجَّهاً، وإلّا للعرض بسببها). خارج الوضع، أو لا شركة أخرى تملك القسم: كما كان حرفاً.
class RenewInboxSection extends StatelessWidget {
  const RenewInboxSection({super.key, this.max = 5});
  final int max;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([RenewRequestsState.gate, MergedBell.tick]),
      builder: (context, _) {
        final snap0 = RenewRequestsState.gate.value;
        final snap = snap0 != null && snap0.on ? snap0 : null;
        final others = MergedBell.renew;
        // القسم يجمع أكثر من شركة ⇒ كلّ صفٍّ بشارة شركته (صفّ المفتوحة كذلك)
        final mixed = others.isNotEmpty;
        final rows = <({RenewRequest r, MergedBellRenew? part})>[
          for (final r in snap?.items ?? const <RenewRequest>[]) (r: r, part: null),
          for (final p in others)
            for (final r in p.items) (r: r, part: p),
        ];
        if (rows.isEmpty) return const SizedBox.shrink();
        if (mixed) rows.sort((a, b) => compareOpenFirst(a.r, b.r));
        final pending = (snap?.pending ?? 0) + MergedBell.renewPending;
        return Column(key: const ValueKey('renew-inbox'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.sm),
            child: Row(children: [
              Icon(LucideIcons.inbox300, size: 18, color: AppColors.warning),
              const SizedBox(width: Sp.sm),
              Text(tl('طلبات التجديد'), style: AppType.bodyBold(color: AppColors.textHi)),
              const SizedBox(width: Sp.sm),
              if (pending > 0)
                Container(
                  key: const ValueKey('renew-inbox-count'),
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.pill)),
                  child: Text('$pending', style: AppType.microBold(color: AppColors.warningOnSoft)),
                ),
              const Spacer(),
              TextButton(
                key: const ValueKey('renew-inbox-all'),
                onPressed: () => unawaited(_openAllRenew(context, everyCompany: mixed)),
                child: Text(tl('الكلّ')),
              ),
            ]),
          ),
          for (final x in rows.take(max)) ...[
            RenewRequestTile(
              request: x.r,
              companyTag: mixed ? RowCompanyTag(key: ValueKey('renew-tile-co-${x.r.id}'), companyKey: x.part?.company.key, fontSize: 11) : null,
              onTap: () => _openBellRenew(context, x.r, x.part),
            ),
            const SizedBox(height: Sp.sm),
          ],
          if (rows.length > max)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('renew-inbox-more'),
                onPressed: () => unawaited(_openAllRenew(context, everyCompany: mixed)),
                child: Text(tl('و{0} غيرها…', [rows.length - max])),
              ),
            ),
          const SizedBox(height: Sp.md),
        ]);
      },
    );
  }
}

/// من الجرس: طلب المفتوحة لها صراحةً (كما كان)؛ وطلب شركةٍ أخرى ([part]) بمفتاحها — صورته وقراراته لها، وللعرض بسببها حين لا
/// يقبلها خادمها موجَّهةً ([MergedBellRenew.viewOnly]). بعد الإغلاق يُقرأ جرس «كل الشركات» ثانيةً (قرارٌ أخرجه من «بانتظارك»).
Future<void> _openBellRenew(BuildContext context, RenewRequest r, MergedBellRenew? part) async {
  if (part == null) return showRenewRequestSheet(context, r, openCompany: true);
  await showRenewRequestSheet(context, r,
      readOnlyCompany: part.viewOnly ? part.company.name : null, companyKey: part.company.key, routedExec: part.exec && !part.viewOnly);
  unawaited(MergedBell.ensureFresh(force: true));
}
