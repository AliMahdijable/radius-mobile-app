import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/balance_requests_api.dart';
import '../../api/company_route.dart';
import '../../api/managers_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import '../managers/sheets/balance_op_sheet.dart';
import 'balance_request_widgets.dart';
import '../../core/widgets/money_text.dart';
import '../../core/widgets/width_switch.dart';
import '../../core/util/format.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «طلبات الرصيد» — داخل «المدراء» للمدير الأعلى (المالك ٢٣ نوفمبر). طلبات مدرائه الفرعيّين: «بانتظارك» (ومعها «قيد التأكّد»)،
/// «مقبولة»، «مرفوضة». «قبول وشحن» يفتح نافذة «شحن رصيد» نفسها معبّأةً بالمبلغ وبما اختاره هو («استلمته» كما هي) ومعها رقم
/// الطلب — الخادم يحجزه قبل الساس ويختمه بعده فلا يُشحن مرّتين.
class IncomingBalanceRequestsScreen extends StatefulWidget {
  const IncomingBalanceRequestsScreen({super.key, this.focusId});

  /// من إشعار: الطلب نفسه يُفتح فوق القائمة.
  final int? focusId;

  @override
  State<IncomingBalanceRequestsScreen> createState() => _IncomingBalanceRequestsScreenState();
}

enum _Tab { pending, done, closed }

class _IncomingBalanceRequestsScreenState extends State<IncomingBalanceRequestsScreen> {
  _Tab _tab = _Tab.pending;
  IncomingPage? _page;
  bool _loading = true;
  bool _failed = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load(openFocus: true);
  }

  String get _status => switch (_tab) { _Tab.pending => 'pending', _Tab.done => 'done', _Tab.closed => 'closed' };

  Future<void> _load({bool openFocus = false}) async {
    final gen = ++_gen;
    setState(() {
      _loading = _page == null;
      _failed = false;
    });
    final p = await BalanceRequestsApi.incoming(status: _status, limit: 50);
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      _failed = p == null;
      if (p != null) _page = p;
    });
    unawaited(BalanceReqState.refreshCount(force: true));
    if (openFocus && p != null && widget.focusId != null) {
      for (final r in p.items) {
        if (r.id == widget.focusId) {
          unawaited(_details(r));
          break;
        }
      }
    }
  }

  Future<void> _details(BalanceRequest r) async {
    final changed = await showBalanceRequestDetails(context, r);
    if (changed == true && mounted) await _load();
  }

  Future<void> _accept(BalanceRequest r) async {
    if (await acceptBalanceRequest(context, r) && mounted) await _load();
  }

  Future<void> _reject(BalanceRequest r) async {
    if (await rejectBalanceRequest(context, r) && mounted) await _load();
  }

  Future<void> _resolve(BalanceRequest r, bool charged) async {
    if (await resolveBalanceRequest(context, r, charged: charged) && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = _page;
    final waiting = p == null ? 0 : p.pending + p.processing;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(tl('طلبات الرصيد'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: tl('طلبات الرصيد'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          key: const ValueKey('balreq-incoming-list'),
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
          children: [
            Wrap(spacing: 7, runSpacing: 7, children: [
              for (final t in _Tab.values)
                SheetQuickChip(
                  key: ValueKey('balreq-tab-${t.name}'),
                  label: switch (t) {
                    _Tab.pending => waiting > 0 ? tl('بانتظارك {0}', [waiting]) : tl('بانتظارك'),
                    _Tab.done => tl('مقبولة'),
                    _Tab.closed => tl('مرفوضة'),
                  },
                  selected: _tab == t,
                  onTap: () {
                    if (_tab == t) return;
                    setState(() {
                      _tab = t;
                      _page = null;
                    });
                    _load();
                  },
                ),
            ]),
            const SizedBox(height: Sp.md),
            if (_loading)
              const Padding(padding: EdgeInsets.all(Sp.xl), child: LookLoading(child: Center(child: CircularProgressIndicator())))
            else if (_failed && p == null)
              Padding(
                padding: const EdgeInsets.all(Sp.xl),
                child: Column(children: [
                  Text(tl('تعذّر تحميل الطلبات'), style: AppType.body(color: AppColors.textMid)),
                  TextButton(onPressed: _load, child: Text(tl('إعادة المحاولة'))),
                ]),
              )
            else if (p == null || p.items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Sp.xl),
                child: Text(
                  _tab == _Tab.pending ? tl('لا طلبات بانتظارك') : tl('لا شيء هنا بعد'),
                  textAlign: TextAlign.center,
                  style: AppType.body(color: AppColors.textLow),
                ),
              )
            else
              for (final r in p.items) ...[
                _IncomingCard(
                  request: r,
                  onOpen: () => _details(r),
                  onAccept: r.isPending ? () => _accept(r) : null,
                  onReject: r.isPending ? () => _reject(r) : null,
                  onResolve: r.isProcessing ? (charged) => _resolve(r, charged) : null,
                ),
                const SizedBox(height: Sp.sm),
              ],
          ],
        ),
      ),
    );
  }
}

class _IncomingCard extends StatelessWidget {
  const _IncomingCard({required this.request, required this.onOpen, this.onAccept, this.onReject, this.onResolve});
  final BalanceRequest request;
  final VoidCallback onOpen;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final void Function(bool charged)? onResolve;

  /// يبقى للاسم وسطره ١٠٠ نقطةٍ (بسلّم الخطّ) بجانب المبلغ؟ — المبلغ بنمطه نفسه (النمط المحيط مدموجاً + سلّم الخطّ)، والصورة ٤٢.
  static bool _amountFitsBeside(({TextStyle base, TextScaler scaler, TextDirection dir}) fit, num amount, double w) {
    final tp = TextPainter(
      text: TextSpan(text: balanceReqIqd(amount), style: fit.base.merge(AppType.amount().copyWith(fontSize: 20))),
      textDirection: fit.dir,
      textScaler: fit.scaler,
      maxLines: 1,
    )..layout();
    final amountW = tp.width;
    tp.dispose();
    return w - 42 - Sp.md - Sp.sm - amountW >= fit.scaler.scale(100);
  }

  @override
  Widget build(BuildContext context) {
    final r = request;
    final sub = r.sub;
    final title = sub?.title ?? '—';
    final initial = title.characters.isEmpty ? tl('؟') : title.characters.first;
    final ai = r.ai;
    final aiLine = ai != null && ai.status == 'done' && ai.lines.isNotEmpty ? ai.lines.first : null;
    final fit = (base: DefaultTextStyle.of(context).style, scaler: MediaQuery.textScalerOf(context), dir: Directionality.of(context));
    final avatar = CircleAvatar(
      radius: 21,
      backgroundColor: AppTone.info.softBg,
      child: Text(initial, style: AppType.title(color: AppTone.info.fill)),
    );
    final who = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, maxLines: 2, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
      Text(
        [if (sub?.username != null && sub!.username != title) sub.username!, balanceReqWhen(r.createdAt)].join(' · '),
        maxLines: 3,
        style: AppType.muted(),
      ),
    ]);
    final amount = moneyText(balanceReqIqd(r.amount), style: AppType.amount(color: AppColors.textHi).copyWith(fontSize: 20));
    return BalanceReqCard(
      key: ValueKey('balreq-in-${r.id}'),
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // المبلغ بجانب الاسم حين يبقى للاسم وسطره عرضٌ مريح (بالقياس)؛ وإلّا ينزل المبلغ وحاله سطراً تحته — كان الاسم يُعصر بجانب
        // «IQD 500,000» فينكسر اليوزر حرفاً حرفاً (V4، أضيق شاشة ×١٫٢). WidthSwitch لا LayoutBuilder.
        WidthSwitch(
          fits: (w) => _amountFitsBeside(fit, r.amount, w),
          wide: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            avatar,
            const SizedBox(width: Sp.md),
            Expanded(child: who),
            const SizedBox(width: Sp.sm),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              FittedBox(fit: BoxFit.scaleDown, child: amount),
              const SizedBox(height: Sp.xs),
              BalanceReqStatusChip(r, forParent: true),
            ]),
          ]),
          narrow: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [avatar, const SizedBox(width: Sp.md), Expanded(child: who)]),
            const SizedBox(height: Sp.sm),
            Row(children: [
              BalanceReqStatusChip(r, forParent: true),
              const Spacer(),
              Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: amount)),
            ]),
          ]),
        ),
        const SizedBox(height: Sp.sm),
        Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: [
          BalanceReqMethodChip(r),
          if (r.hasImage) ToneChip(label: tl('بوصل'), icon: LucideIcons.image300, dense: true),
        ]),
        if (aiLine != null) ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(
            icon: LucideIcons.scanText300,
            tone: aiLine.level == 'ok' ? AppTone.success : aiLine.level == 'warn' ? AppTone.warning : AppTone.info,
            text: tl('قراءة الوصل: {0}', [iqdText(aiLine.text)]), // نصّ الخادم «500,000 د.ع» ⇒ بعملة التطبيق
          ),
        ] else if (ai != null && ai.status == 'pending') ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(icon: LucideIcons.scanText300, text: tl('قراءة الوصل… لحظات')),
        ],
        if (r.isPending && r.payMethod == 'cash') ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(icon: LucideIcons.banknote300, tone: AppTone.warning, text: tl('يسلّمك نقداً — اشحن بعد أن تستلم')),
        ],
        if (r.isPending && r.payMethod == 'loan') ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(icon: LucideIcons.info300, tone: AppTone.info, text: tl('آجل — يُشحن ويصبح ديناً عليه')),
        ],
        if (r.isProcessing) ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(
            icon: LucideIcons.triangleAlert300,
            tone: AppTone.warning,
            text: r.unverified
                ? tl('لم يتأكّد الشحن — راجع رصيده بالساس ثمّ اختر')
                : tl('قيد الشحن — إن بقي هكذا راجع رصيده ثمّ اختر'),
          ),
        ],
        if (r.status == 'done' && r.done != null) ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(
            icon: LucideIcons.circleCheck300,
            tone: AppTone.success,
            text: [
              tl('شُحن {0}', [balanceReqIqd(r.done!.amount ?? r.amount)]),
              if (r.done!.viaLabel.isNotEmpty) r.done!.isLoan ? tl('آجل') : tl('استلمته {0}', [r.done!.viaLabel]),
              if (r.decidedBy != null) tl('بيد {0}', [r.decidedBy]),
            ].join(' · '),
          ),
        ],
        if (r.status == 'rejected' && r.rejectReason != null) ...[
          const SizedBox(height: Sp.sm),
          BalanceReqHint(icon: LucideIcons.messageSquareText300, tone: AppTone.danger, text: tl('سبب الرفض: {0}', [r.rejectReason])),
        ],
        if (onAccept != null || onReject != null) ...[
          const SizedBox(height: Sp.md),
          Row(children: [
            if (onAccept != null)
              Expanded(
                child: FilledButton.icon(
                  key: ValueKey('balreq-accept-${r.id}'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.brand, minimumSize: const Size.fromHeight(46)),
                  onPressed: onAccept,
                  icon: const Icon(LucideIcons.circleCheck300, size: 18, color: AppColors.onBrand),
                  label: Text(tl('قبول وشحن'), style: AppType.button(color: AppColors.onBrand)),
                ),
              ),
            if (onReject != null) ...[
              const SizedBox(width: Sp.sm),
              OutlinedButton(
                key: ValueKey('balreq-reject-${r.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(96, 46)),
                onPressed: onReject,
                child: Text(tl('رفض'), style: AppType.button(color: AppColors.error)),
              ),
            ],
          ]),
        ],
        if (onResolve != null) ...[
          const SizedBox(height: Sp.md),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                key: ValueKey('balreq-resolve-done-${r.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: () => onResolve!(true),
                child: Text(tl('تمّ الشحن'), style: AppType.button(color: AppColors.textHi)),
              ),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: OutlinedButton(
                key: ValueKey('balreq-resolve-pending-${r.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: () => onResolve!(false),
                child: Text(tl('لم يُشحن'), style: AppType.button(color: AppColors.textHi)),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}

// ─────────────── الإجراءات (مشتركةٌ بين القائمة والتفاصيل والإشعار) ───────────────

/// «قبول وشحن»: نافذة «شحن رصيد» نفسها معبّأة (المبلغ، الآجل، «استلمته» بما اختاره هو) ومعها رقم الطلب ⇒ true إن شُحن.
Future<bool> acceptBalanceRequest(BuildContext context, BalanceRequest r) async {
  final sasId = int.tryParse(r.sub?.sasId ?? '');
  if (sasId == null) {
    unawaited(showSheetSnack(context, tl('تعذّر معرفة المدير الفرعيّ — حدّث القائمة'), isError: true));
    return false;
  }
  // حساب المدير الفرعيّ من ساس الصفحة المفتوحة (القسم لها وحدها)
  final m = await CompanyRoute.runOpen(() => ManagersApi.details(sasId));
  if (!context.mounted) return false;
  if (m == null) {
    unawaited(showSheetSnack(context, tl('تعذّر قراءة حساب المدير الفرعيّ من الساس — حاول بعد قليل'), isError: true));
    return false;
  }
  final done = await showBalanceOpSheet(
    context,
    m,
    preselected: BalanceOpKind.deposit,
    fromRequest: BalanceOpPrefill(
      requestId: r.id,
      amount: r.amount,
      isLoan: r.payMethod == 'loan',
      via: r.suggestedVia,
      label: r.methodLabel,
    ),
  );
  unawaited(BalanceReqState.refreshCount(force: true));
  return done == true;
}

/// «رفض» بسببٍ اختياريّ يراه الفرعيّ ⇒ true إن رُفض.
Future<bool> rejectBalanceRequest(BuildContext context, BalanceRequest r) async {
  final reason = await showAppSheet<String>(
    context: context,
    barrierColor: AppColors.scrim,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RejectSheet(request: r),
  );
  if (reason == null || !context.mounted) return false;
  final res = await BalanceRequestsApi.reject(r.id, reason);
  if (!context.mounted) return false;
  unawaited(showSheetSnack(context, res.ok ? tl('رُفض الطلب — وصله إشعار') : (res.message ?? tl('تعذّر الرفض')), isError: !res.ok));
  unawaited(BalanceReqState.refreshCount(force: true));
  return res.ok;
}

/// ورقة الرفض تملك حقلها (يُتخلّص منه مع الورقة بعد انتهاء حركتها) ⇒ السبب (قد يكون فارغاً) أو null إن أُغلقت.
class _RejectSheet extends StatefulWidget {
  const _RejectSheet({required this.request});
  final BalanceRequest request;

  @override
  State<_RejectSheet> createState() => _RejectSheetState();
}

class _RejectSheetState extends State<_RejectSheet> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.circleX300,
        title: tl('رفض الطلب'),
        subtitle: '${r.sub?.title ?? ''} · ${balanceReqIqd(r.amount)}',
        tint: AppTone.danger.fill,
        tintBg: AppTone.danger.softBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: SheetSection(
        label: tl('سبب الرفض'),
        hint: tl('يراه هو'),
        child: SheetNoteField(
          key: const ValueKey('balreq-reject-reason'),
          controller: _ctrl,
          hint: tl('مثلاً: المبلغ بالصورة غير المطلوب — أرسل الوصل الصحيح'),
          maxLength: 200,
          minLines: 2,
        ),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('balreq-reject-confirm'),
        label: tl('رفض الطلب'),
        icon: LucideIcons.circleX300,
        color: AppColors.error,
        onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
      ),
    );
  }
}

/// حسم «قيد التأكّد»: [charged] تمّ الشحن (راجعت رصيده) / لم يُشحن (يعود للانتظار) ⇒ true إن حُسم.
Future<bool> resolveBalanceRequest(BuildContext context, BalanceRequest r, {required bool charged}) async {
  final yes = await showConfirmSheet(
    context,
    title: charged ? tl('تمّ شحنه فعلاً؟') : tl('لم يُشحن؟'),
    message: charged
        ? tl('راجعت رصيده بالساس ووصل {0} — يُختم الطلب «شُحن» ويصله إشعار', [balanceReqIqd(r.attempt?.amount ?? r.amount)])
        : tl('راجعت رصيده بالساس ولم يصل شيء — يعود الطلب «بانتظارك» وتشحنه من جديد'),
    confirmLabel: charged ? tl('نعم، تمّ الشحن') : tl('نعم، لم يُشحن'),
    icon: charged ? LucideIcons.circleCheck300 : LucideIcons.rotateCcw300,
  );
  if (yes != true || !context.mounted) return false;
  final res = await BalanceRequestsApi.resolve(r.id, charged: charged);
  if (!context.mounted) return false;
  if (!res.ok) unawaited(showSheetSnack(context, res.message ?? tl('تعذّر الحفظ'), isError: true));
  unawaited(BalanceReqState.refreshCount(force: true));
  return res.ok;
}

/// تفاصيل الطلب: صورة الحوالة و«قراءة الوصل» والأسطر ⇒ true إن تغيّر (قُبل/رُفض/حُسم).
Future<bool?> showBalanceRequestDetails(BuildContext context, BalanceRequest r) => showAppSheet<bool>(
      context: context,
      barrierColor: AppColors.scrim,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _DetailsSheet(request: r),
    );

class _DetailsSheet extends StatefulWidget {
  const _DetailsSheet({required this.request});
  final BalanceRequest request;

  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  Future<dynamic>? _img;

  @override
  void initState() {
    super.initState();
    if (widget.request.hasImage) _img = BalanceRequestsApi.image(widget.request.id);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final ai = r.ai;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.handCoins300,
        title: tl('طلب رصيد — {0}', [r.sub?.title ?? '']),
        subtitle: tl('أرسله {0}{1}', [balanceReqWhen(r.createdAt), r.hasImage ? tl(' · بوصل') : '']),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_img != null) ...[
          FutureBuilder<dynamic>(
            future: _img,
            builder: (context, snap) {
              final bytes = snap.data;
              return Container(
                key: const ValueKey('balreq-detail-image'),
                height: 320,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(R.card),
                  border: Border.all(color: AppColors.border),
                ),
                child: snap.connectionState != ConnectionState.done
                    ? const Center(child: CircularProgressIndicator())
                    : bytes == null
                        ? Center(child: Text(tl('حُذفت صورة الحوالة (٧ أيّام) أو تعذّر تحميلها'), style: AppType.body(color: AppColors.textLow)))
                        : InteractiveViewer(
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Center(
                                child: Text(tl('تعذّر عرض صورة الحوالة'), style: AppType.body(color: AppColors.textLow)),
                              ),
                            ),
                          ),
              );
            },
          ),
          const SizedBox(height: Sp.md),
        ],
        if (ai != null && ai.status == 'done' && ai.lines.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: (ai.level == 'ok' ? AppTone.success : ai.level == 'warn' ? AppTone.warning : AppTone.info).softBg,
              borderRadius: BorderRadius.circular(R.card / 2),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('قراءة الوصل'), style: AppType.label(color: AppColors.textMid)),
              const SizedBox(height: Sp.xs),
              for (final l in ai.lines)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(l.text, style: AppType.body(color: AppColors.textHi)),
                ),
            ]),
          ),
          const SizedBox(height: Sp.md),
        ],
        SheetRowsGroup(rows: [
          SheetRowData(label: tl('المبلغ المطلوب'), value: balanceReqIqd(r.amount), strong: true),
          SheetRowData(label: tl('كيف دفع'), value: r.methodLabel),
          if (r.note != null) SheetRowData(label: tl('ملاحظته'), value: r.note!),
          SheetRowData(label: tl('الحال'), value: balanceReqStatus(r, forParent: true).label),
          if (r.sub?.username != null) SheetRowData(label: tl('اليوزر'), value: r.sub!.username!),
        ]),
      ]),
      footer: r.isPending
          ? SheetFooterBar(
              key: const ValueKey('balreq-detail-accept'),
              label: tl('قبول وشحن — {0}', [balanceReqIqd(r.amount)]),
              icon: LucideIcons.circleCheck300,
              onPressed: () async {
                if (await acceptBalanceRequest(context, r) && context.mounted) Navigator.of(context).pop(true);
              },
              leading: SheetFooterIconButton(
                key: const ValueKey('balreq-detail-reject'),
                icon: LucideIcons.x300,
                color: AppColors.error,
                onTap: () async {
                  if (await rejectBalanceRequest(context, r) && context.mounted) Navigator.of(context).pop(true);
                },
              ),
            )
          : null,
    );
  }
}

/// نقر إشعار «طلب رصيد» (الأعلى) أو «طلبك شُحن/رُفض» (الفرعيّ) ⇒ القسم نفسه؛ غيره false.
Future<bool> openBalanceRequestPush(NavigatorState nav, Map<String, String> data, {required Widget Function() subScreen}) async {
  final type = data['type'];
  if (type == 'balance_request') {
    unawaited(BalanceReqState.refreshCount(force: true));
    await nav.push(MaterialPageRoute(
        builder: (_) => IncomingBalanceRequestsScreen(focusId: int.tryParse(data['request_id'] ?? ''))));
    return true;
  }
  if (type == 'balance_request_update') {
    unawaited(BalanceReqState.refreshMe(force: true));
    await nav.push(MaterialPageRoute(builder: (_) => subScreen()));
    return true;
  }
  return false;
}
