import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart';
import '../../api/company_route.dart';
import '../../api/debt_due_api.dart';
import '../../api/free_users_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/merged_company.dart' show MergedProvider;
import '../../models/subscriber.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_text.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../auto_activate/auto_activate_sheet.dart';
import '../desktop/desk_widgets.dart';
import '../subscribers/sheets/add_debt_sheet.dart';
import '../subscribers/sheets/movements_sheet.dart';
import '../subscribers/sheets/pay_debt_sheet.dart';
import '../subscribers/sheets/subscriber_picker_sheet.dart';
import '../subscribers/widgets/subscriber_actions.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «اليوزرات الفري» بالتطبيق (٢٦ نوفمبر — المالك: «تمام كلشي يعني تطبيق وويب»): يوزرٌ تعطيه الشركة فري يُخصَّص لمشترك بسعره
/// الشهريّ؛ البيع يشغّله ويمدّ «مدفوع لحدّ» بنفس الساعة، والنظام يطفّيه عند انتهائه ويبلّغ المشترك. كالموقع /v2/free-users حرفاً:
/// التخصيص، البيع/التجديد (نقدي/جزئي/دين)، التعديل، السجلّ، «مدّة فحص» لصفحات الفحص، الترك — و«تسديد» و«إضافة دين» بنوافذ صفحة
/// المشتركين نفسها باسم الحامل ورقمه، و«كشف حساب» من بداية حامله. الموظّف بلا مفتاحٍ يرى الزرّ مقفلاً بمكانه لا مخفيّاً.
/// الأزرار (٢٦ نوفمبر — المالك: «مو منطقي … وماخذات مساحه … وزر التسديد مفترض مايظهر الا من يكون بالدين حاكي العمليات»):
/// بنمط «العمليات» بصفحة المشترك — أربع بلاطات (بيع/تجديد · السجلّ · كشف حساب · المزيد) وشيت «إجراءات أخرى» للباقي، وبلوك الدين
/// بزرّ «تسديد» حين يكون عليه دينٌ معروف وحده.
/// «التجديد التلقائي» (١٥ ديسمبر — المالك: «لازم نخلي مثل جدول التفعيل تلقائي بالدين او نقدي او اجل حال اليوزر العادي» ثمّ «ينطفي
/// بوقته وسقف الدين اختياري»): بـ«المزيد» ← «التجديد التلقائي» (البلاطات الأربع كما قرّرها المالك)، وسطر حاله على البطاقة حين تكون له
/// قاعدة — قاعدة «التفعيل التلقائي» نفسها والخادم يعرفها فريّاً فيبيعه شهراً قبل «مدفوع حتى» بدقائق. الموظّف بلا صلاحيّتها ⇒ مقفل.
/// «لحدّ تاريخ» و«تعديل تاريخ الانتهاء» (١٥ ديسمبر — المالك: «نحتاج نضيف ميزة تخصيص تاريخ الانتهاء… الوكيل يثبت تاريخ انتهاء معين…
/// كل ما يوصل هذا التاريخ… يسوي له اكسباير» ثمّ «ماكو مشكلة تمام نبدي بيها»): رقاقةٌ بنافذة البيع تختار اليوم (المدّة والمجموع من
/// الخادم)، وسطر «التجديد التلقائي» بالنافذة نفسها، و«المزيد» ← «تعديل تاريخ الانتهاء» يقدّم الموعد أو يؤخّره بلا بيع (free.manage).
class FreeUsersScreen extends StatefulWidget {
  const FreeUsersScreen({super.key});

  static String get title => tl('اليوزرات الفري');

  /// «كل الشركات» (١٨ ديسمبر — بند «قيد العمل» من الرئيسيّة؛ الخادم: free-users · free-user-*): يوزرات شركة الشريط بمكانها —
  /// القائمة والدين والسجلّ وعرض «لحدّ تاريخ» لها، والتخصيص (بمرجع نافذة المشترك) والبيع والتعديل والترك و«تعديل تاريخ الانتهاء»
  /// صريحةٌ بمفتاحها، مقفلةٌ بسببها ما لم يقبلها الخادم موجَّهةً (routed_writes). التسديد وإضافة الدين والكشف بنوافذ المشترك نفسها
  /// بشركته، و«التجديد التلقائي» بقواعد شركته. «مدّة الفحص» للمفتوحة وحدها. الوطنيّ القديم وفايبر اكس لا تعطيها ⇒ «غير متاح».
  static Widget mergedPage() => MergedSection(
        prefixes: const ['/api/v2/free-users'],
        perms: const ['free.view'],
        lockTitle: title,
        serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit,
        servesNote: tl('هذه الشركة لا تعطي «اليوزرات الفري» — للساس وايرث لنك والشركات المُضافة'),
        child: const FreeUsersScreen(),
      );

  @override
  State<FreeUsersScreen> createState() => _FreeUsersScreenState();
}

class _FreeUsersScreenState extends State<FreeUsersScreen> {
  FreeList? _list;
  bool _loading = true;
  FreeState? _view; // null = الكلّ
  int? _busy;

  /// «التجديد التلقائي»: قواعد الصفحة (لمن عنده الصلاحيّة) — null = لم تُقرأ أو تعذّرت (لا زرّ ولا سطر، لا رقمٌ كاذب).
  AaList? _aa;

  /// الموظّف بلا الصلاحيّة: الميزة مفتوحة للصفحة (علامات القائمة) ⇒ الزرّ مقفلٌ بمكانه.
  bool _aaLockedOn = false;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة) — تُلتقط مرّةً: القسم يبني الشاشة من جديد لكلّ شركة.
  late final String? _co = MergedSection.routeKeyOf(context);

  /// «كل الشركات»: سبب قفل كتابات القسم لشركته — موظّفٌ على صفحةٍ ليست صفحته، أو الخادم لا يقبلها موجَّهةً الآن (routed_writes).
  /// null: مفتوحة، والمفتوحة دائماً null.
  String? get _routedLock {
    final co = _co;
    if (co == null) return null;
    return MergedOps.writeLockAt(co) ?? (_list?.routedWrites == true ? null : _openOnlyText());
  }

  /// قفل «التجديد التلقائي» من هنا لشركة القسم — مفتاحه بالخادم مفتاح «التفعيل التلقائي» (قائمة قواعدها تعلنه).
  String? get _aaRoutedLock {
    final co = _co;
    if (co == null) return null;
    return MergedOps.writeLockAt(co) ?? (_aa?.routedWrites == true ? null : _openOnlyText());
  }

  static String _openOnlyText() => mergedWord(tl('من صفحتها الآن — افتحها وحدها من «شركاتي»'), tl('من صفحتها الآن — انتقل إليها من «صفحاتي»'));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final aa = _loadAa();
    // قائمة القسم بشركته («كل الشركات»)؛ خارج الوضع كما كانت
    final l = await _at(_co, FreeUsersApi.list);
    if (!mounted) return;
    setState(() {
      _list = l;
      _loading = false;
    });
    // حال المفتوحة العامّة (الرئيسيّة والجرس وصفحة المشترك) لها وحدها — شركة قسمٍ غيرها لا تُكتب فيها
    if (l != null && _co == null) FreeUsersState.seen(l);
    await aa;
  }

  Future<void> _loadAa() async {
    // «كل الشركات»: قواعد شركة القسم (مسارها خارج بادئة القسم ⇒ صريحةٌ بمفتاحها) — شركةٌ لا تعطيه موجَّهاً ⇒ لا زرّ ولا سطر
    final co = _co;
    if (!MergedMode.can(co, kAaPerm)) {
      final on = await _at(co, AutoActivateApi.featureOn);
      if (!mounted) return;
      setState(() => _aaLockedOn = on == true);
      return;
    }
    final r = await _at(co, AutoActivateApi.list);
    if (!mounted || !r.ok || r.data == null) return;
    if (co == null) AutoActivateState.seen(r.data!);
    setState(() => _aa = r.data);
  }

  /// يظهر «التجديد التلقائي»: الميزة مفتوحة للصفحة، أو شركتها لا تدعمه (مقفلٌ بسببه)، أو موظّفٌ بلا صلاحيّته (مقفل).
  bool get _aaVisible {
    final a = _aa;
    if (a != null) return a.enabled || !a.supported;
    return _aaLockedOn;
  }

  AaRule? _aaRuleOf(FreeItem it) => [
        for (final r in _aa?.rules ?? const <AaRule>[])
          if (r.idx == it.idx) r
      ].firstOrNull;

  /// تعمل القاعدة بموعدها (لا موقوفة ولا ملغاة لهالمرّة).
  static bool _aaRunning(AaRule? r) => r != null && r.enabled && r.nextAt != null && !r.skipped;

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.errorFill : null,
    ));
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
          title: Text(FreeUsersScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: FreeUsersScreen.title,
      ),
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                children: _body(),
              ),
            ),
    );
  }

  List<Widget> _body() {
    final l = _list;
    if (l == null) return [_center(LucideIcons.wifiOff300, tl('تعذّرت قراءة اليوزرات الفري'), tl('اسحب للأسفل لإعادة المحاولة'))];
    if (!l.enabled) return [_center(LucideIcons.gift300, tl('«اليوزرات الفري» غير مفعّلة لحسابك بعد'), l.reason ?? '')];
    final s = l.summary ?? const FreeSummary();
    final items = [
      for (final it in l.items)
        if (_view == null || it.state == _view) it
    ];
    final canManage = MergedMode.can(_co, 'free.manage');
    final lock = _routedLock;
    return [
      Text(tl('بِع يوزرات الشركة الفري شهريّاً لمشتركيك — يُطفأ اليوزر تلقائيّاً عند انتهاء مدّته ويُبلَّغ المشترك، والبيع يدخل التقارير والتسوية'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
      const SizedBox(height: Sp.md),
      // البطاقتان بالسطر بارتفاعٍ واحد (تسميةٌ تلتفّ لا تُطيل جارتها وحدها)
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: _stat(LucideIcons.gift300, tl('يعمل'), s.active, AppColors.success, AppColors.successSoftBg, FreeState.active)),
          const SizedBox(width: Sp.sm),
          Expanded(
              child: _stat(
                  LucideIcons.hourglass300, tl('ينتهي خلال يوم'), s.endingSoon, AppColors.warningOnSoft, AppColors.warningSoftBg, FreeState.active)),
        ]),
      ),
      const SizedBox(height: Sp.sm),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
              child: _stat(LucideIcons.power300, tl('منتهٍ — مطفأ'), s.expired, AppColors.dangerOnSoft, AppColors.dangerSoftBg, FreeState.expired)),
          const SizedBox(width: Sp.sm),
          Expanded(child: _stat(LucideIcons.clock300, tl('بانتظار البيع'), s.pending, AppColors.info, AppColors.infoSoftBg, FreeState.pending)),
        ]),
      ),
      if (s.sales30 > 0) ...[
        const SizedBox(height: Sp.sm),
        _card(Wrap(spacing: Sp.lg, runSpacing: Sp.xs, children: [
          _kv(tl('آخر ٣٠ يوماً'), tl('{0} بيع', [s.sales30])),
          _kv(tl('المجموع'), '$kCurrencyCode ${formatIQD(s.total30)}'),
          _kv(tl('المستلم'), '$kCurrencyCode ${formatIQD(s.paid30)}'),
          if (s.debt30 > 0) _kv(tl('دين'), '$kCurrencyCode ${formatIQD(s.debt30)}', color: AppColors.dangerOnSoft),
        ])),
      ],
      const SizedBox(height: Sp.md),
      FilledButton.icon(
        key: const ValueKey('free-assign'),
        // «كل الشركات»: كتابة شركة القسم مقفلةٌ بسببها بمكانها (نقرته السبب)
        onPressed: !canManage ? null : (lock != null ? () => showNoPermission(context, action: true, message: lock) : _assign),
        icon: Icon(canManage && lock == null ? LucideIcons.userPlus300 : LucideIcons.lock300, size: 18),
        label: Text(tl('تخصيص يوزر')),
      ),
      const SizedBox(height: Sp.md),
      // يلتفّ لسطرٍ ثانٍ ولا يُقصّ عند الحافّة (٣٢٠ بخطٍّ ×١٫٢)
      Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: [
        _chip(null, tl('الكلّ')),
        _chip(FreeState.active, tl('يعمل')),
        _chip(FreeState.expired, tl('منتهٍ')),
        _chip(FreeState.pending, tl('بانتظار البيع')),
      ]),
      const SizedBox(height: Sp.md),
      if (items.isEmpty)
        _center(LucideIcons.gift300, _view == null ? tl('لا يوزرات فري مخصَّصة بعد') : tl('لا شيء بهذه الحالة'),
            tl('خصّص يوزراً فري أعطته الشركة لمشترك بسعره الشهريّ — يُطفأ تلقائيّاً بنفس الساعة حين تنتهي مدّته'))
      else
        for (final it in items) ...[_itemCard(l, it), const SizedBox(height: Sp.sm)],
    ];
  }

  // ═══════════════ البطاقة ═══════════════

  Widget _itemCard(FreeList l, FreeItem it) {
    final canSell = MergedMode.can(_co, 'free.sell');
    final canPay = MergedMode.can(_co, 'subscribers.pay_debt');
    final canStatement = MergedMode.can(_co, 'subscribers.view_activity');
    final busy = _busy == it.id;
    final (badgeFg, badgeBg, badgeText) = switch (it.state) {
      FreeState.active => (AppColors.success, AppColors.successSoftBg, tl('يعمل')),
      FreeState.expired => (AppColors.dangerOnSoft, AppColors.dangerSoftBg, tl('منتهٍ — مطفأ')),
      FreeState.pending => (AppColors.warningOnSoft, AppColors.warningSoftBg, tl('بانتظار البيع')),
    };
    return _card(
      key: ValueKey('free-card-${it.id}'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.subName ?? tl('بلا اسم مشترك'),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
              const SizedBox(height: 2),
              // سطران حين لا يتّسع (أضيق شاشة: «free77@najaf · 0770…») — اليوزر والهاتف كاملين
              Text(iso([it.username, if (it.subPhone != null) it.subPhone!].join(' · ')),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
            decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(R.pill)),
            child: Text(badgeText, style: AppType.microBold(color: badgeFg)),
          ),
        ]),
        const SizedBox(height: Sp.sm),
        Row(children: [
          Expanded(child: _box(tl('السعر الشهريّ'), '$kCurrencyCode ${formatIQD(it.price)}')),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: _box(tl('مدفوع حتى'), it.paidUntil == null ? '—' : iso(it.paidUntil!),
                foot: it.paidUntil == null ? null : freeLeftText(it.minutesLeft)),
          ),
        ]),
        if (it.failCount > 0 && it.state == FreeState.active) ...[
          const SizedBox(height: Sp.sm),
          Container(
            padding: const EdgeInsets.all(Sp.sm),
            decoration: BoxDecoration(
              color: AppColors.warningSoftBg,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.warningSoftBorder),
            ),
            child: Text(tl('انتهت مدّته ولم يُطفأ {0} بعد — النظام يعيد المحاولة ({1})', [l.where, it.failCount]),
                style: AppType.label(color: AppColors.warningOnSoft)),
          ),
        ],
        if (it.inDebt) ...[
          const SizedBox(height: Sp.sm),
          _debtBlock(it, canPay: canPay, busy: busy),
        ],
        if (_aaRuleOf(it) case final rule?) ...[
          const SizedBox(height: Sp.sm),
          _aaStatus(it, rule),
        ],
        const SizedBox(height: Sp.md),
        // «العمليات» كصفحة المشترك: أربع بلاطات بصفٍّ واحد، والباقي في «المزيد»
        SubscriberActionTiles(actions: [
          SubAction(
            key: ValueKey('free-btn-sell-${it.id}'),
            icon: LucideIcons.badgeDollarSign300,
            label: it.state == FreeState.pending ? tl('بيع') : tl('تجديد'),
            filled: true,
            locked: !canSell,
            unavailable: _routedLock,
            onTap: busy ? null : () => _sell(it),
          ),
          SubAction(
            key: ValueKey('free-btn-hist-${it.id}'),
            icon: LucideIcons.history300,
            label: tl('السجلّ'),
            onTap: busy ? null : () => _history(it),
          ),
          SubAction(
            key: ValueKey('free-btn-stmt-${it.id}'),
            icon: LucideIcons.fileText300,
            label: tl('الكشف'),
            locked: !canStatement,
            onTap: busy ? null : () => _statement(it),
          ),
          SubAction(
            key: ValueKey('free-btn-more-${it.id}'),
            icon: Icons.more_horiz_rounded,
            label: tl('المزيد'),
            busy: busy,
            onTap: busy ? null : () => _more(l, it),
          ),
        ]),
      ]),
    );
  }

  /// بلوك الدين (٢٦ نوفمبر — المالك: «زر التسديد مفترض مايظهر الا من يكون بالدين»): عليه دينٌ معروف ⇒ المبلغ وزرّ «تسديد» بجانبه،
  /// كبلوك الدين بصفحة المشترك. لا دين ⇒ لا بلوك ولا «تسديد» أبداً؛ دينٌ لا يُعرف (خادمٌ أقدم، دين الساس، تعذّرٌ) ⇒ «تسديد» في «المزيد».
  Widget _debtBlock(FreeItem it, {required bool canPay, required bool busy}) => Container(
        key: ValueKey('free-debt-${it.id}'),
        padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.sm, Sp.sm, Sp.sm),
        decoration: BoxDecoration(
          color: AppColors.dangerSoftBg,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.dangerSoftBorder),
        ),
        child: Row(children: [
          Icon(LucideIcons.circleAlert300, size: 18, color: AppColors.dangerOnSoft),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tl('عليه دين'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.dangerOnSoft)),
              Text(iso('$kCurrencyCode ${formatIQD(it.debt!)}'),
                  key: ValueKey('free-debt-amount-${it.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.bodyBold(color: AppColors.dangerOnSoft)),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          FilledButton.icon(
            key: ValueKey('free-btn-pay-${it.id}'),
            // المقفل بمكانه: نقرته رسالة القفل (لا مخفيّ ولا معطّلٌ صامت)
            onPressed: !canPay ? () => showNoPermission(context, action: true) : (busy ? null : () => _debt(it, pay: true)),
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: Sp.md)),
            icon: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
                : Icon(canPay ? LucideIcons.handCoins300 : LucideIcons.lock300, size: 16),
            label: Text(tl('تسديد')),
          ),
        ]),
      );

  /// سطر «التجديد التلقائي» على البطاقة حين تكون لليوزر قاعدة: حالها بكلمات الخادم (متى وبأيّ دفع وسقف الدين)، ونقرته الورقة.
  Widget _aaStatus(FreeItem it, AaRule r) {
    final head = aaHeadline(r);
    final on = _aaRunning(r);
    final fg = on ? AppColors.success : AppColors.textMid;
    return Material(
      key: ValueKey('free-auto-status-${it.id}'),
      color: on ? AppColors.successSoftBg : AppColors.surfaceSunken,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.md),
        side: BorderSide(color: on ? AppColors.successSoftBorder : AppColors.border),
      ),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        onTap: _busy == it.id ? null : () => _auto(it),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.sm, Sp.sm, Sp.sm),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.calendarClock300, size: 16, color: fg)),
            const SizedBox(width: Sp.sm),
            // النصّ كاملاً يلتفّ (لا قصّ بأضيق شاشة)
            Expanded(child: Text(head.text, style: AppType.label(color: on ? AppColors.textHi : AppColors.textMid).copyWith(height: 1.45))),
            const SizedBox(width: Sp.xs),
            Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textMid),
          ]),
        ),
      ),
    );
  }

  /// «المزيد» = شيت «إجراءات أخرى» نفسه بصفحة المشترك: الدين، ثمّ اليوزر (تعديل، مدّة فحص لصفحات الفحص، ترك بالأحمر).
  Future<void> _more(FreeList l, FreeItem it) {
    final canManage = MergedMode.can(_co, 'free.manage');
    final canPay = MergedMode.can(_co, 'subscribers.pay_debt');
    final canAddDebt = MergedMode.can(_co, 'subscribers.add_debt');
    final lock = _routedLock;
    final aa = _aa;
    final aaRule = _aaRuleOf(it);
    return showMoreActionsSheet(context, subtitle: it.username, groups: [
      SubActionGroup(tl('الدين'), [
        if (!it.debtKnown)
          SubAction(
            key: ValueKey('free-btn-pay-${it.id}'),
            icon: LucideIcons.handCoins300,
            label: tl('تسديد'),
            locked: !canPay,
            onTap: () => _debt(it, pay: true),
          ),
        SubAction(
          key: ValueKey('free-btn-debt-${it.id}'),
          icon: LucideIcons.circlePlus300,
          label: tl('إضافة دين'),
          locked: !canAddDebt,
          onTap: () => _debt(it, pay: false),
        ),
      ]),
      SubActionGroup(tl('اليوزر'), [
        // «التجديد التلقائي» (١٥ ديسمبر): يُباع شهراً بموعده بالدفع المختار — مقفلٌ بلا صلاحيّته، ومقفلٌ بسببه إن لم تدعمه شركته
        if (_aaVisible)
          SubAction(
            key: ValueKey('free-btn-auto-${it.id}'),
            icon: LucideIcons.calendarClock300,
            label: tl('التجديد التلقائي'),
            color: _aaRunning(aaRule) ? AppColors.successFill : null,
            meta: _aaMeta(aaRule),
            locked: !MergedMode.can(_co, kAaPerm),
            unavailable: aa != null && !aa.supported ? (aa.reason ?? tl('غير متاحٍ لشركتك بعد')) : _aaRoutedLock,
            onTap: () => _auto(it),
          ),
        // «تعديل تاريخ الانتهاء» بلا بيع (١٥ ديسمبر) — خادمٌ يعرفه وحده (حدود التقويم بالقائمة)
        if (it.setUntilMin != null && it.setUntilMax != null)
          SubAction(
            key: ValueKey('free-btn-until-${it.id}'),
            icon: LucideIcons.calendarCog300,
            label: tl('تعديل تاريخ الانتهاء'),
            locked: !canManage,
            unavailable: lock,
            onTap: () => _until(l, it),
          ),
        SubAction(
          key: ValueKey('free-btn-edit-${it.id}'),
          icon: LucideIcons.pencil300,
          label: tl('تعديل الاسم والهاتف والسعر'),
          locked: !canManage,
          unavailable: lock,
          onTap: () => _edit(it),
        ),
        // «مدّة الفحص» لصفحات الفحص وحدها ولا تُوجَّه — للمفتوحة وحدها
        if (l.test && it.state == FreeState.active && canManage && _co == null)
          SubAction(
            key: ValueKey('free-btn-test-${it.id}'),
            icon: LucideIcons.timer300,
            label: tl('مدّة فحص'),
            onTap: () => _shorten(it),
          ),
        SubAction(
          key: ValueKey('free-btn-release-${it.id}'),
          icon: LucideIcons.logOut300,
          label: tl('ترك اليوزر'),
          color: AppColors.error,
          locked: !canManage,
          unavailable: lock,
          onTap: () => _release(l, it),
        ),
      ]),
    ]);
  }

  // ═══════════════ الأفعال ═══════════════

  Future<void> _assign() async {
    final picked = await showSubscriberPickerSheet(context, title: tl('اختر اليوزر الفري'));
    if (picked == null || !mounted) return;
    // «كل الشركات»: المنتقي يعرض مشتركي الشركات كلّها («الكل») — اليوزر يُخصَّص لمشتركٍ من شركة القسم وحدها (رقمه بساسها)
    if (MergedMode.active.value) {
      final rowKey = picked.companyKey;
      final same = _co != null ? rowKey == _co : await MergedMode.isOpenKey(rowKey);
      if (!mounted) return;
      if (!same) {
        return _snack(
            mergedWord(tl('هذا المشترك من شركةٍ أخرى — اختر مشتركاً من الشركة المعروضة هنا'),
                tl('هذا المشترك من صفحةٍ أخرى — اختر مشتركاً من الصفحة المعروضة هنا')),
            error: true);
      }
    }
    final idx = picked.idx;
    if (idx == null || idx.isEmpty) return _snack(tl('اليوزر بلا رقمٍ بالشركة — اختر غيره'), error: true);
    if ((_list?.items ?? const []).any((x) => x.idx == idx)) return _snack(tl('هذا اليوزر مخصَّصٌ مسبقاً'), error: true);
    final done = await showAppSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _FormSheet(
        title: _named(tl('تخصيص يوزر فري'), _co),
        subtitle: picked.username,
        submitLabel: tl('تخصيص'),
        // «كل الشركات»: بشركة القسم وبمرجع نافذة المشترك فيها (يسكّه قبل الإرسال)
        submit: (name, phone, price, confirm) => _co == null
            ? FreeUsersApi.create(idx: idx, subName: name, subPhone: phone, price: price, confirmNotFree: confirm)
            : MergedOps.writeAt(
                _co, idx, () => FreeUsersApi.create(idx: idx, subName: name, subPhone: phone, price: price, confirmNotFree: confirm)),
        doneText: tl('خُصِّص اليوزر — بِعه الآن ليبدأ اشتراكه'),
      ),
    );
    if (done == true) await _load();
  }

  Future<void> _edit(FreeItem it) async {
    final done = await showAppSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _FormSheet(
        title: _named(tl('تعديل'), _co),
        subtitle: it.username,
        submitLabel: tl('حفظ'),
        name: it.subName ?? '',
        phone: it.subPhone ?? '',
        price: it.price,
        submit: (name, phone, price, _) => _at(_co, () => FreeUsersApi.update(it.id, subName: name, subPhone: phone, price: price)),
        doneText: tl('حُفظ — السعر الجديد للبيع القادم'),
      ),
    );
    if (done == true) await _load();
  }

  /// سطر الزرّ: الموعد القصير، أو «ملغى لهالمرّة»، أو «ينتظر بيعك» — كزرّ صفحة المشترك.
  static String? _aaMeta(AaRule? r) {
    if (r == null || !r.enabled) return null;
    if (r.nextAt == null) return tl('ينتظر بيعك');
    if (r.skipped) return tl('ملغى لهالمرّة');
    return aaWhenShort(r.nextAt);
  }

  /// ورقة «التجديد التلقائي — فري» لليوزر: قاعدته إن كانت، والحفظ/الإيقاف يعيد قراءة القواعد.
  Future<void> _auto(FreeItem it) async {
    final l = _aa;
    if (l == null) return;
    // «كل الشركات»: شركة القسم تُلتقط عند فتح الورقة — كتاباتها صريحةٌ بها وبمرجع نافذة المشترك، واقتراح «موعد التسديد» منها
    final co = _co;
    final why = _aaRoutedLock;
    if (why != null) return showNoPermission(context, action: true, message: why);
    final out = await showAutoActivateSheet(
      context,
      idx: it.idx,
      title: _named(it.subName ?? it.username, co),
      username: it.username,
      current: _aaRuleOf(it),
      notifyDaysMax: l.notifyDaysMax,
      frozen: l.frozen,
      free: true,
      save: co == null
          ? null
          : (i, {required mode, required repeat, runAt, required payment, partialAmount, required notifyDays, dueDays, dueMode, maxDebt}) =>
              MergedOps.writeAt(
                  co,
                  i,
                  () => AutoActivateApi.save(i,
                      mode: mode,
                      repeat: repeat,
                      runAt: runAt,
                      payment: payment,
                      partialAmount: partialAmount,
                      notifyDays: notifyDays,
                      dueDays: dueDays,
                      dueMode: dueMode,
                      maxDebt: maxDebt)),
      skip: co == null ? null : (i, on) => MergedOps.writeAt(co, i, () => AutoActivateApi.skip(i, on)),
      remove: co == null ? null : (i) => MergedOps.writeAt(co, i, () => AutoActivateApi.remove(i)),
      dueFetch: co == null ? null : () => CompanyRoute.run(co, () => DebtDueApi.forSub(idx: it.idx, username: it.username.trim())),
    );
    if (out == null || !mounted) return;
    _snack(out.removed ? tl('توقّف التجديد التلقائي') : tl('حُفظ التجديد التلقائي'));
    await _loadAa();
  }

  Future<void> _sell(FreeItem it) async {
    final done = await showAppSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _SellSheet(
        item: it,
        companyKey: _co,
        // سطر «التجديد التلقائي» بنافذة البيع (١٥ ديسمبر — المالك: «وهم نفعل له نظام التفعيل التلقائي… آجل أو نقدي»)
        auto: _aaVisible
            ? _SellAuto(
                rule: _aaRuleOf(it),
                locked: !MergedMode.can(_co, kAaPerm),
                unavailable: _aa != null && !_aa!.supported ? (_aa!.reason ?? tl('غير متاحٍ لشركتك بعد')) : _aaRoutedLock,
                open: () async {
                  await _auto(it);
                  return _aaRuleOf(it);
                },
              )
            : null,
      ),
    );
    if (done == true) await _load();
  }

  /// «تعديل تاريخ الانتهاء» بلا بيع (١٥ ديسمبر).
  Future<void> _until(FreeList l, FreeItem it) async {
    final done = await showAppSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _UntilSheet(item: it, where: l.where, companyKey: _co),
    );
    if (done == true) await _load();
  }

  Future<void> _history(FreeItem it) => showAppSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _HistorySheet(item: it, companyKey: _co),
      );

  /// المشترك لنوافذ صفحة المشتركين: اسم الحامل ورقمه، ودينه من دفتر شركته (notes كما تقرؤه النافذة). «كل الشركات»: بشركة القسم
  /// ([Subscriber.companyKey]) — التسديد والدين والكشف يعملون موجَّهين لها بمرجع نافذته وأقفالهم.
  Subscriber _subOf(FreeItem it, num? balance) => Subscriber.fromJson({
        'idx': it.idx,
        'username': it.username,
        'firstname': it.subName ?? it.username,
        'lastname': '',
        'phone': it.subPhone,
        if (balance != null) 'notes': '$balance',
      }).withCompany(_co);

  Future<void> _debt(FreeItem it, {required bool pay}) async {
    setState(() => _busy = it.id);
    final d = await _at(_co, () => FreeUsersApi.debt(it.id));
    if (!mounted) return;
    setState(() => _busy = null);
    if (!d.ok) return _snack(d.message ?? tl('تعذّرت قراءة الدين الآن'), error: true);
    final sub = _subOf(it, d.balance);
    final ok = pay ? await showPayDebtSheet(context, sub) : await showAddDebtSheet(context, sub);
    if (ok == true) await _load();
  }

  Future<void> _statement(FreeItem it) => showMovementsSheet(context, _subOf(it, null), from: freeDay(it.holderFrom));

  Future<void> _shorten(FreeItem it) async {
    final ctrl = TextEditingController(text: '5');
    final m = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('مدّة الفحص')),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: tl('ينتهي بعد كم دقيقة؟ (١–١٢٠)')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tl('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())), child: Text(tl('تقصير'))),
        ],
      ),
    );
    ctrl.dispose();
    if (m == null || m < 1 || m > 120 || !mounted) return;
    setState(() => _busy = it.id);
    final r = await _at(_co, () => FreeUsersApi.testShorten(it.id, m));
    if (!mounted) return;
    setState(() => _busy = null);
    if (!r.ok) return _snack(r.message ?? tl('تعذّر تقصير المدّة'), error: true);
    _snack(tl('ينتهي بعد {0} — راقب الإطفاء والرسالة', [arMinutes(m)]));
    await _load();
  }

  Future<void> _release(FreeList l, FreeItem it) async {
    final sure = await _confirm(tl('ترك «{0}»؟', [it.username]), tl('لن يديره النظام بعدها (لا بيع ولا إطفاء).'), tl('ترك'));
    if (sure != true || !mounted) return;
    var enable = false;
    if (it.state == FreeState.expired) {
      enable = await _confirm(tl('إرجاعه شغّالاً {0}؟', [l.where]), tl('كما أعطته الشركة'), tl('نعم، شغّله')) == true;
      if (!mounted) return;
    }
    setState(() => _busy = it.id);
    final r = await _at(_co, () => FreeUsersApi.release(it.id, enable: enable));
    if (!mounted) return;
    setState(() => _busy = null);
    if (!r.ok) return _snack(r.message ?? tl('تعذّر الترك'), error: true);
    _snack(tl('تُرك اليوزر — لم يعد النظام يديره'));
    await _load();
  }

  Future<bool?> _confirm(String title, String body, String yes) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إلغاء'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
          ],
        ),
      );

  // ═══════════════ عناصر ═══════════════

  Widget _chip(FreeState? v, String label) => ChoiceChip(
        key: ValueKey('free-view-${v?.name ?? 'all'}'),
        label: Text(label),
        selected: _view == v,
        showCheckmark: false,
        onSelected: (_) => setState(() => _view = v),
      );

  Widget _card(Widget child, {Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: child,
      );

  Widget _box(String label, String value, {String? foot}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs + 2),
        decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, maxLines: 1, style: AppType.bodyStrong(color: AppColors.textHi)),
          ),
          if (foot != null) Text(foot, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
        ]),
      );

  Widget _kv(String k, String v, {Color? color}) => Text.rich(TextSpan(children: [
        TextSpan(text: '$k ', style: AppType.label(color: AppColors.textMid)),
        TextSpan(text: iso(v), style: AppType.bodyStrong(color: color ?? AppColors.textHi)),
      ]));

  Widget _stat(IconData icon, String label, int n, Color fg, Color bg, FreeState view) => Look.shadowed(
      radius: R.lg,
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        child: InkWell(
          borderRadius: BorderRadius.circular(Look.radius(R.lg)),
          onTap: () => setState(() => _view = view),
          child: Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.radius(R.lg)),
              border: Border.all(color: _view == view ? fg : AppColors.border),
            ),
            // الأيقونة والرقم بسطر، والتسمية تحته بعرض البطاقة كلّه — «ينتهي خلال يوم» كانت تُقصّ عند ٣٢٠ بخطٍّ ×١٫٢
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.sm)),
                  child: Icon(icon, size: 18, color: fg),
                ),
                const Spacer(),
                Text('$n', style: AppType.statValue(color: fg)),
              ]),
              const SizedBox(height: Sp.xs),
              Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid)),
            ]),
          ),
        ),
      ));

  Widget _center(IconData icon, String title, String sub) => Padding(
        padding: const EdgeInsets.only(top: Sp.mega),
        child: Column(children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, shape: BoxShape.circle),
            child: Icon(icon, size: 30, color: AppColors.brand),
          ),
          const SizedBox(height: Sp.md),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyStrong(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ]),
      );
}

/// «الفري بكل النظام» (١٥ ديسمبر): نافذة البيع نفسها من صفحة المشترك (زرّ «تجديد فري» بدل تفعيل الشركة) — true ⇒ بِيع.
/// القائمة تُقرأ من جديد بعد البيع (التاريخ بالكارت والصفحة).
Future<bool> showFreeSellSheet(BuildContext context, FreeItem it) async {
  final done = await showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SellSheet(item: it),
  );
  if (done == true) unawaited(FreeUsersState.ensureFresh(force: true));
  return done == true;
}

/// نداءٌ بشركة القسم ([key] — «كل الشركات») صريحاً، وبلا مفتاح ⇒ كما كان حرفاً (الشركة المفتوحة، أو خارج الوضع).
Future<T> _at<T>(String? key, Future<T> Function() body) => key == null ? body() : CompanyRoute.run(key, body);

/// [text] ومعه اسم شركة القسم [key] (رأس نوافذ الكتابة والمال)؛ بلا مفتاح ⇒ كما هو.
String _named(String text, String? key) => key == null ? text : MergedOps.withCompany(text, key);

// ═══════════════ تخصيص / تعديل ═══════════════

typedef _Submit = Future<FreeResult> Function(String name, String phone, int price, bool confirmNotFree);

/// «شهر» · «شهران» · «3 أشهر» · «12 شهراً».
String _monthsText(int m) => switch (m) {
      1 => tl('شهر'),
      2 => tl('شهران'),
      >= 3 && <= 10 => tl('{0} أشهر', [m]),
      _ => tl('{0} شهراً', [m]),
    };

/// «شهر و17 يوماً» · «يوم» · «3 أشهر و5 أيّام» — مدّة بيعٍ «لحدّ تاريخ» بالفصحى وتمييزها (كالخادم spanText).
String _spanText(int months, int days) {
  final m = months == 0 ? '' : _monthsText(months);
  final d = switch (days) {
    <= 0 => '',
    1 => tl('يوم'),
    2 => tl('يومان'),
    <= 10 => tl('{0} أيّام', [days]),
    _ => tl('{0} يوماً', [days]),
  };
  if (m.isNotEmpty && d.isNotEmpty) return tl('{0} و{1}', [m, d]);
  return m.isNotEmpty ? m : d;
}

/// «YYYY-MM-DD» من تاريخٍ اختاره التقويم.
String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// «YYYY-MM-DD HH:MM» من نصّ الخادم (بغداد) — للعرض.
String _cut16(String? s) => s == null ? '—' : (s.length > 16 ? s.substring(0, 16) : s);

/// التقويم بحدود الخادم: [first]/[last] «YYYY-MM-DD»؛ البداية [initial] أو بعد شهرٍ تقريباً من أوّل يوم.
Future<DateTime?> _pickDay(BuildContext context, {required String first, required String last, String? initial, required String help}) {
  final f = DateTime.tryParse(first);
  final l = DateTime.tryParse(last);
  if (f == null || l == null || l.isBefore(f)) return Future<DateTime?>.value();
  var init = DateTime.tryParse(initial ?? '') ?? f.add(const Duration(days: 29));
  if (init.isBefore(f)) init = f;
  if (init.isAfter(l)) init = l;
  return showDatePicker(
    context: context,
    initialDate: init,
    firstDate: f,
    lastDate: l,
    helpText: help,
    cancelText: tl('إلغاء'),
    confirmText: tl('تأكيد'),
  );
}

String _digits(String v) => v.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${'٠١٢٣٤٥٦٧٨٩'.indexOf(m[0]!)}').replaceAll(RegExp(r'[^\d]'), '');

class _FormSheet extends StatefulWidget {
  const _FormSheet({
    required this.title,
    required this.subtitle,
    required this.submitLabel,
    required this.submit,
    required this.doneText,
    this.name = '',
    this.phone = '',
    this.price,
  });

  final String title, subtitle, submitLabel, doneText;
  final _Submit submit;
  final String name, phone;
  final int? price;

  @override
  State<_FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<_FormSheet> {
  late final _name = TextEditingController(text: widget.name);
  late final _phone = TextEditingController(text: widget.phone);
  late final _price = TextEditingController(text: widget.price == null ? '' : '${widget.price}');
  bool _busy = false;
  String? _warn;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _price.dispose();
    super.dispose();
  }

  int get _priceValue => int.tryParse(_digits(_price.text)) ?? 0;

  Future<void> _go({bool confirm = false}) async {
    setState(() => _busy = true);
    final r = await widget.submit(_name.text.trim(), _digits(_phone.text), _priceValue, confirm);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(widget.doneText)));
      return;
    }
    if (r.code == 'FREE_NOT_FREE_LOOKING') {
      setState(() => _warn = r.message ?? tl('لا يبدو هذا اليوزر فري'));
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر الآن'), isError: true);
  }

  Widget _field(String label, TextEditingController c, {TextInputType? type, bool ltr = false, String? hint}) => SheetSection(
        label: label,
        child: SheetBox(
          child: TextField(
            controller: c,
            keyboardType: type,
            textDirection: ltr ? TextDirection.ltr : null,
            style: AppType.input(),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(isDense: true, border: InputBorder.none, hintText: hint),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.gift300,
        title: widget.title,
        subtitle: widget.subtitle,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _busy ? tl('جارٍ…') : widget.submitLabel,
        icon: LucideIcons.check300,
        enabled: !_busy && _priceValue > 0,
        busy: _busy,
        onPressed: () => _go(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _field(tl('اسم المشترك'), _name, hint: tl('الاسم الذي يظهر بالرسائل والتقارير')),
        const SizedBox(height: Sp.md),
        _field(tl('رقم الواتساب'), _phone, type: TextInputType.phone, ltr: true, hint: '07XXXXXXXXX'),
        const SizedBox(height: Sp.md),
        _field(tl('السعر الشهريّ ({0})', [kCurrencyCode]), _price, type: TextInputType.number, ltr: true, hint: '25000'),
        if (_warn != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            key: const ValueKey('free-not-free-warn'),
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: AppColors.warningSoftBg,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.warningSoftBorder),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_warn!, style: AppType.label(color: AppColors.warningOnSoft).copyWith(height: 1.5)),
              const SizedBox(height: Sp.sm),
              OutlinedButton(onPressed: _busy ? null : () => _go(confirm: true), child: Text(tl('هو فري — خصّصه'))),
            ]),
          ),
        ],
      ]),
    );
  }
}

// ═══════════════ بيع / تجديد ═══════════════

/// سطر «التجديد التلقائي» بنافذة البيع (١٥ ديسمبر): قاعدة اليوزر إن كانت، وفتح ورقتها (يعيد القاعدة بعد الحفظ أو الإيقاف).
class _SellAuto {
  const _SellAuto({required this.rule, required this.locked, required this.open, this.unavailable});
  final AaRule? rule;
  final bool locked;
  final String? unavailable;
  final Future<AaRule?> Function() open;
}

class _SellSheet extends StatefulWidget {
  const _SellSheet({required this.item, this.auto, this.companyKey});
  final FreeItem item;
  final _SellAuto? auto;

  /// «كل الشركات»: شركة القسم (null ⇒ المفتوحة كما كانت) — العرض والبيع صريحان بها.
  final String? companyKey;

  @override
  State<_SellSheet> createState() => _SellSheetState();
}

class _SellSheetState extends State<_SellSheet> {
  int _months = 1;
  String _pay = 'cash';
  final _partial = TextEditingController();
  bool _busy = false;
  String? _repeat;
  String? _unknown;

  /// «لحدّ تاريخ» (١٥ ديسمبر): اليوم المختار «YYYY-MM-DD» (null = بالأشهر)، وحساب الخادم له.
  String? _until;
  FreeQuote? _quote;
  bool _quoting = false;
  late AaRule? _aaRule = widget.auto?.rule;

  @override
  void dispose() {
    _partial.dispose();
    super.dispose();
  }

  bool get _dateOn => widget.item.untilMin != null && widget.item.untilMax != null;
  int get _total => _until == null ? widget.item.price * _months : (_quote?.ok == true ? _quote!.total : 0);
  int get _partialValue => int.tryParse(_digits(_partial.text)) ?? 0;
  bool get _partialOk => _pay != 'partial-cash' || (_partialValue > 0 && _partialValue < _total);
  bool get _periodOk => _until == null || (!_quoting && (_quote?.ok ?? false));

  Future<void> _pickUntil() async {
    final it = widget.item;
    final picked = await _pickDay(context, first: it.untilMin!, last: it.untilMax!, initial: _until, help: tl('يُطفأ يوم…'));
    if (picked == null || !mounted) return;
    final ymd = _ymd(picked);
    setState(() {
      _until = ymd;
      _quote = null;
      _quoting = true;
    });
    final q = await _at(widget.companyKey, () => FreeUsersApi.quote(it.id, ymd));
    if (!mounted || _until != ymd) return;
    setState(() {
      _quote = q;
      _quoting = false;
    });
  }

  Future<void> _openAuto() async {
    final a = widget.auto;
    if (a == null) return;
    if (a.locked) return showNoPermission(context, action: true);
    if (a.unavailable != null) return showSheetSnack(context, a.unavailable!, isError: true);
    final r = await a.open();
    if (mounted) setState(() => _aaRule = r);
  }

  Future<void> _go({bool confirmRepeat = false}) async {
    setState(() => _busy = true);
    final r = await _at(
        widget.companyKey,
        () => FreeUsersApi.sell(widget.item.id,
            months: _until == null ? _months : null,
            until: _until,
            paymentType: _pay,
            partialAmount: _pay == 'partial-cash' ? _partialValue : null,
            confirmRepeat: confirmRepeat));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final until = '${r.data['paid_until'] ?? ''}';
      final warning = r.data['warning']?.toString();
      Navigator.of(context).pop(true);
      final m = ScaffoldMessenger.maybeOf(context);
      m?.showSnackBar(SnackBar(
          content: Text(tl(
              'تمّ البيع — مدفوع حتى {0}'
              '{1}{2}',
              [
            until.length > 16 ? until.substring(0, 16) : until,
            r.data['enabled_now'] == true ? tl(' (شُغّل اليوزر)') : '',
            warning == null || warning.isEmpty ? '' : '\n$warning'
          ]))));
      return;
    }
    if (r.code == 'RECENT_DUPLICATE') {
      setState(() => _repeat = r.message ?? tl('بيعٌ قريب على هذا اليوزر'));
    } else if (r.code == 'OUTCOME_UNKNOWN' || r.code == CompanyRouteCodes.sessionExpired || r.code == CompanyRouteCodes.upstream) {
      // «كل الشركات»: جلسة الشركة سقطت أو ساسها لم يُجب أثناء البيع الموجَّه ⇒ «لم يتأكّد» (نصّ الخادم) لا «تعذّر»
      setState(() => _unknown = r.message ?? tl('لم يتأكّد البيع — تحقّق قبل أيّ تكرار'));
    } else if (r.code == FreeUsersApi.noReply) {
      // انقطع قبل ردّ الخادم ⇒ ربّما تمّ البيع (FreeUsersApi.noReply) — لا «تعذّر» ولا ضغطةٌ ثانية حتى يُراجَع
      setState(() =>
          _unknown = tl('انقطع الاتّصال قبل ردّ الخادم — لم يتأكّد البيع. أغلق النافذة واسحب القائمة للتحديث، وتأكّد من «مدفوع حتى» قبل أيّ تكرار.'));
    } else {
      showSheetSnack(context, r.message ?? tl('تعذّر البيع'), isError: true);
    }
  }

  /// المدّة المختارة باليوم: «جارٍ الحساب…»، أو المدّة والنهاية (من الخادم)، أو رسالة الرفض.
  Widget _untilBox() {
    final q = _quote;
    if (_quoting || q == null) {
      return SheetBox(
        key: const ValueKey('free-until-quote'),
        child: Text(tl('جارٍ حساب المدّة…'), style: AppType.label(color: AppColors.textMid)),
      );
    }
    if (!q.ok) {
      return SheetBox(
        key: const ValueKey('free-until-quote'),
        child: Text(q.message ?? tl('تعذّر حساب المدّة الآن'), style: AppType.label(color: AppColors.dangerOnSoft).copyWith(height: 1.45)),
      );
    }
    return SheetBox(
      key: const ValueKey('free-until-quote'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_spanText(q.months, q.days), style: AppType.bodyStrong(color: AppColors.textHi)),
        const SizedBox(height: 2),
        Text(tl('يُطفأ {0} (بتوقيت بغداد)', [iso(_cut16(q.until))]), style: AppType.label(color: AppColors.textMid)),
        if (q.days > 0) ...[
          const SizedBox(height: 2),
          Text(tl('الأيّام الزائدة بسعر الشهر ÷ ٣٠ لكلّ يوم'), style: AppType.micro(color: AppColors.textMid)),
        ],
      ]),
    );
  }

  /// سطر «التجديد التلقائي»: حال القاعدة بكلمات الخادم، أو «مطفأ — فعّله»؛ نقرته ورقة القاعدة (مقفلٌ بلا صلاحيّتها).
  Widget _autoRow(_SellAuto a) {
    final r = _aaRule;
    final on = r != null && r.enabled && r.nextAt != null && !r.skipped;
    final text = r != null ? aaHeadline(r).text : tl('التجديد التلقائي مطفأ — يُطفأ اليوزر عند انتهاء مدّته');
    final fg = on ? AppColors.success : AppColors.textMid;
    return Material(
      key: const ValueKey('free-sell-auto'),
      color: on ? AppColors.successSoftBg : AppColors.surfaceSunken,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.md),
        side: BorderSide(color: on ? AppColors.successSoftBorder : AppColors.border),
      ),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        onTap: _busy ? null : _openAuto,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.sm, Sp.sm, Sp.sm),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.calendarClock300, size: 16, color: fg)),
            const SizedBox(width: Sp.sm),
            Expanded(
                child: Text(text,
                    maxLines: 4, overflow: TextOverflow.ellipsis, style: AppType.label(color: on ? AppColors.textHi : AppColors.textMid).copyWith(height: 1.45))),
            const SizedBox(width: Sp.xs),
            if (a.locked)
              Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.lock300, size: 16, color: AppColors.textMid))
            else
              Text(r == null ? tl('فعّله') : tl('تعديل'), style: AppType.labelBold(color: AppColors.brand)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final it = widget.item;
    final auto = widget.auto;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.badgeDollarSign300,
        title: '${it.state == FreeState.pending ? 'بيع' : 'تجديد'} — ${it.title}',
        subtitle: _named(tl('{0} · {1} شهريّاً', [iso(it.username), iso('$kCurrencyCode ${formatIQD(it.price)}')]), widget.companyKey),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _busy ? tl('جارٍ البيع…') : (_total > 0 ? tl('بيع {0} {1}', [kCurrencyCode, formatIQD(_total)]) : tl('بيع')),
        icon: LucideIcons.check300,
        enabled: !_busy && _periodOk && _total > 0 && _partialOk && _unknown == null,
        busy: _busy,
        onPressed: () => _go(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetSection(
          label: tl('المدّة'),
          child: Wrap(spacing: 7, runSpacing: 7, children: [
            for (final m in const [1, 2, 3, 6, 12])
              SheetQuickChip(
                label: _monthsText(m),
                selected: _until == null && _months == m,
                onTap: () => setState(() {
                  _months = m;
                  _until = null;
                  _quote = null;
                  _quoting = false;
                }),
              ),
            // «لحدّ تاريخ» (١٥ ديسمبر): يومٌ يختاره الوكيل — الإطفاء فيه بساعة البيع
            if (_dateOn)
              SheetQuickChip(
                key: const ValueKey('free-period-date'),
                label: _until == null ? tl('حتى تاريخ…') : tl('حتى {0}', [iso(_until!)]),
                selected: _until != null,
                onTap: () {
                  if (!_busy) _pickUntil();
                },
              ),
          ]),
        ),
        if (_until != null) ...[
          const SizedBox(height: Sp.sm),
          _untilBox(),
        ],
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('الدفع'),
          child: Wrap(spacing: 7, runSpacing: 7, children: [
            for (final p in [('cash', tl('نقدي')), ('partial-cash', tl('جزئي')), ('non-cash', tl('دين'))])
              SheetQuickChip(label: p.$2, selected: _pay == p.$1, onTap: () => setState(() => _pay = p.$1)),
          ]),
        ),
        if (_pay == 'partial-cash') ...[
          const SizedBox(height: Sp.md),
          SheetSection(
            label: tl('المدفوع الآن ({0})', [kCurrencyCode]),
            child: SheetBox(
              child: TextField(
                key: const ValueKey('free-partial'),
                controller: _partial,
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                style: AppType.input(),
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
              ),
            ),
          ),
        ],
        const SizedBox(height: Sp.md),
        SheetBox(
          child: Row(children: [
            Expanded(child: Text(tl('المجموع'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid))),
            Text(_total > 0 ? iso('$kCurrencyCode ${formatIQD(_total)}') : '—',
                key: const ValueKey('free-sell-total'), style: AppType.bodyStrong(color: AppColors.textHi)),
          ]),
        ),
        if (auto != null) ...[
          const SizedBox(height: Sp.md),
          _autoRow(auto),
        ],
        if (_repeat != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            key: const ValueKey('free-repeat'),
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: AppColors.warningSoftBg,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.warningSoftBorder),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_repeat!, style: AppType.label(color: AppColors.warningOnSoft).copyWith(height: 1.5)),
              const SizedBox(height: Sp.sm),
              OutlinedButton(onPressed: _busy ? null : () => _go(confirmRepeat: true), child: Text(tl('أكّد البيع مرّةً أخرى'))),
            ]),
          ),
        ],
        if (_unknown != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            key: const ValueKey('free-unknown'),
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: AppColors.dangerSoftBg,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.dangerSoftBorder),
            ),
            child: Text(_unknown!, style: AppType.label(color: AppColors.dangerOnSoft).copyWith(height: 1.5)),
          ),
        ],
      ]),
    );
  }
}

// ═══════════════ تعديل تاريخ الانتهاء (بلا بيع) ═══════════════

/// «تعديل تاريخ الانتهاء» (١٥ ديسمبر): يومٌ جديد بساعة «مدفوع حتى» الحاليّة (وإلّا ساعة الحفظ) — بلا مال، وسطرٌ بسجلّ العمليات.
class _UntilSheet extends StatefulWidget {
  const _UntilSheet({required this.item, required this.where, this.companyKey});
  final FreeItem item;
  final String where;

  /// «كل الشركات»: شركة القسم (null ⇒ المفتوحة كما كانت).
  final String? companyKey;

  @override
  State<_UntilSheet> createState() => _UntilSheetState();
}

class _UntilSheetState extends State<_UntilSheet> {
  String? _day;
  bool _busy = false;

  /// ساعة الموعد: ساعة «مدفوع حتى» الحاليّة «HH:MM»، وإلّا null (ساعة الحفظ).
  String? get _hour {
    final p = widget.item.paidUntil;
    return p != null && p.length >= 16 ? p.substring(11, 16) : null;
  }

  Future<void> _pick() async {
    final it = widget.item;
    final d = await _pickDay(context,
        first: it.setUntilMin!, last: it.setUntilMax!, initial: _day ?? it.paidUntil?.substring(0, 10), help: tl('يُطفأ يوم…'));
    if (d != null && mounted) setState(() => _day = _ymd(d));
  }

  Future<void> _save() async {
    final day = _day;
    if (day == null) return;
    setState(() => _busy = true);
    final r = await _at(widget.companyKey, () => FreeUsersApi.setUntil(widget.item.id, day));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      final until = _cut16('${r.data['paid_until'] ?? ''}');
      Navigator.of(context).pop(true);
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(tl('عُدّل — يُطفأ {0}{1}', [until, r.data['enabled_now'] == true ? tl(' (شُغّل اليوزر)') : '']))));
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر تعديل التاريخ'), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final it = widget.item;
    final h = _hour;
    final off = it.state != FreeState.active;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.calendarCog300,
        title: _named(tl('تعديل تاريخ الانتهاء'), widget.companyKey),
        subtitle: it.username,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _busy ? tl('جارٍ…') : tl('حفظ التاريخ'),
        icon: LucideIcons.check300,
        enabled: !_busy && _day != null,
        busy: _busy,
        onPressed: _save,
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetBox(
          child: Row(children: [
            Expanded(child: Text(tl('الآن'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid))),
            Text(it.paidUntil == null ? tl('بانتظار البيع') : iso(_cut16(it.paidUntil)), style: AppType.bodyStrong(color: AppColors.textHi)),
          ]),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('يُطفأ يوم'),
          child: Material(
            key: const ValueKey('free-until-day'),
            color: AppColors.surfaceSunken,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: AppColors.border)),
            child: InkWell(
              customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
              onTap: _busy ? null : _pick,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
                child: Row(children: [
                  Icon(LucideIcons.calendarDays300, size: 18, color: AppColors.textMid),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(
                      _day == null ? tl('اختر اليوم') : (h == null ? iso(_day!) : iso('${_day!} $h')),
                      style: AppType.bodyStrong(color: _day == null ? AppColors.textMid : AppColors.textHi),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: Sp.sm),
        Text(h == null ? tl('الساعة: ساعة الحفظ') : tl('الساعة نفسها: {0}', [iso(h)]), style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(height: Sp.md),
        Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: AppColors.warningSoftBg,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.warningSoftBorder),
          ),
          child: Text(
            off
                ? tl('بلا بيع: لا يُسجَّل مالٌ ولا دين، ويُكتب بسجلّ العمليات باسمك. اليوزر ليس شغّالاً الآن — سيُشغَّل {0} حتى الموعد.',
                    [widget.where])
                : tl('بلا بيع: لا يُسجَّل مالٌ ولا دين، ويُكتب بسجلّ العمليات باسمك.'),
            style: AppType.label(color: AppColors.warningOnSoft).copyWith(height: 1.5),
          ),
        ),
      ]),
    );
  }
}

// ═══════════════ السجلّ ═══════════════

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({required this.item, this.companyKey});
  final FreeItem item;

  /// «كل الشركات»: شركة القسم (null ⇒ المفتوحة كما كانت).
  final String? companyKey;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  ({List<FreeSale> sales, List<FreeEvent> events})? _h;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_at(widget.companyKey, () => FreeUsersApi.history(widget.item.id)).then((h) {
      if (!mounted) return;
      setState(() {
        _h = h;
        _loading = false;
      });
    }));
  }

  String _cut(String? s) => s == null ? '—' : (s.length > 16 ? s.substring(0, 16) : s);

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final h = _h;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.history300,
        title: tl('السجلّ — {0}', [widget.item.title]),
        subtitle: tl('المبيعات والإطفاء والرسائل'),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: _loading
          ? const Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator()))
          : h == null
              ? Text(tl('تعذّرت القراءة الآن'), style: AppType.label(color: AppColors.dangerOnSoft))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SheetSection(
                    label: tl('المبيعات'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (h.sales.isEmpty) Text(tl('لا مبيعات بعد'), style: AppType.muted(color: AppColors.textMid)),
                      for (final s in h.sales) ...[
                        SheetBox(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Row(children: [
                              Expanded(
                                  child: Text('${s.methodLabel} · ${s.days == null ? _monthsText(s.months) : _spanText(s.months, s.days!)}',
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi))),
                              Text(iso('$kCurrencyCode ${formatIQD(s.total)}'), style: AppType.bodyStrong(color: AppColors.textHi)),
                            ]),
                            const SizedBox(height: 2),
                            Text(
                              tl('{0} · حتى {1}{2}', [
                                iso(_cut(s.createdAt)),
                                iso(_cut(s.paidUntilAfter)),
                                s.debt > 0 ? tl(' · دين {0}', [iso('$kCurrencyCode ${formatIQD(s.debt)}')]) : ''
                              ]),
                              style: AppType.micro(color: AppColors.textMid),
                            ),
                          ]),
                        ),
                        const SizedBox(height: Sp.xs),
                      ],
                    ]),
                  ),
                  const SizedBox(height: Sp.md),
                  SheetSection(
                    label: tl('الأحداث'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (h.events.isEmpty) Text(tl('لا أحداث بعد'), style: AppType.muted(color: AppColors.textMid)),
                      for (final e in h.events) ...[
                        SheetBox(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Row(children: [
                              Expanded(
                                  child: Text(e.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi))),
                              Text(iso(_cut(e.createdAt)), style: AppType.micro(color: AppColors.textMid)),
                            ]),
                            // «تعديل التاريخ» (١٥ ديسمبر): من ⇒ إلى · من نفّذ
                            if (e.kind == 'set_until' && e.detail != null) ...[
                              const SizedBox(height: 2),
                              Text(iso(e.detail!), style: AppType.micro(color: AppColors.textMid)),
                            ],
                          ]),
                        ),
                        const SizedBox(height: Sp.xs),
                      ],
                    ]),
                  ),
                ]),
    );
  }
}
