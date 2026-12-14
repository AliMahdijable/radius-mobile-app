import '../../../services/merged_mode.dart';
import '../../company_account/company_account_screen.dart';
import '../../../api/company_account_api.dart';
import 'dart:ui' as ui show TextDirection;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/cards_api.dart';
import '../../../api/dashboard_api.dart';
import '../../../api/merged_dashboard_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/merged_balance_lines.dart';
import '../../../services/merged_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Pair of hero metric cards on the dashboard:
///   • Balance + Points (manager wallet, brand-colored accent)
///   • Debt total + count (warning-colored accent)
///
/// Visual style mirrors the surrounding cards (white surface, soft
/// border, subtle shadow) — no gradient backgrounds per user
/// 'تكدر تسوي شفاف مثل بقية كارتات الداش بورد'. The accent color
/// shows up only on the icon chip + the hero number, which keeps the
/// row consistent with SubscribersCard / HeroRevenueCard while still
/// reading at-a-glance.
///
/// wallet/debtors=null = loading → each cell shows a spinner instead
/// of a fabricated number.
class StatsGrid extends StatelessWidget {
  const StatsGrid({
    super.key,
    required this.wallet,
    required this.debtors,
    this.onOpenDebtors,
    this.balanceLocked = false,
    this.debtLocked = false,
    this.walletLines,
    this.debtSplit,
    this.balanceHidden = false,
    this.debtHidden = false,
    this.debtFailed = false,
  });

  final WalletResult? wallet;

  /// «كل الشركات» بلا شركةٍ مختارة: رصيد كلّ شركةٍ بسطره (لا مجموع — ٨ نوفمبر). null ⇒ الرصيد الواحد كما كان.
  final List<MergedBalanceLine>? walletLines;
  final DebtorsResult? debtors;

  /// «كل الشركات» بلا شركةٍ مختارة (١٠ نوفمبر): المدينون مجموعاً أعلاه ثمّ خانةٌ لكلّ شركة. null ⇒ البطاقة كما كانت
  /// (الوضع العاديّ، أو شركةٌ مختارة في الشريط).
  final MergedDebts? debtSplit;

  /// Tapping the debt card opens the subscribers screen with the
  /// debtors filter pre-applied. No equivalent for the wallet card —
  /// it isn't a list view target.
  final VoidCallback? onOpenDebtors;

  /// نصفا الشبكة مستقلّان لموظّف ايرث لنك: الرصيد يتبع `reports.financial`
  /// (الخادم يقنّعه بدونه: `balance:null`) والمدينون `subscribers.view`.
  ///
  /// ⚠️ النصف المحجوب **يبقى في مكانه مقفلاً** ([LockedCard]) — بلاغ
  /// ٢٠٢٦-١٠-١٤: الاختفاء كان يترك فراغاً يبدو عطلاً. لا «0» ولا دوّارة
  /// لرقمٍ لن يصل، والمقفل لا يفتح قائمة المدينين.
  final bool balanceLocked;
  final bool debtLocked;

  /// «ما يراه الموظّف» (٢٣ نوفمبر): نصفٌ أخفاه المدير عن الموظّف لا يُرسم ولا يُقفل (ليس قسماً ممنوعاً بل معلومةً مخفيّة)،
  /// والآخر بعرض الصفّ.
  final bool balanceHidden;
  final bool debtHidden;

  /// تعذّر جلب المشتركين ولا أرقام قبلها (١١ ديسمبر): المدينون «—» بسطر «تعذّر جلب المشتركين» لا دوّارة إلى الأبد.
  final bool debtFailed;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // الحدّ والحشوة ونصف القطر الافتراضيّة في [LockedCard] هي `_ShellCard`
    // نفسها (R.lg · Sp.md)، فالنصف المقفل يساوي جاره الحيّ.
    //
    // والرصيد المقفل يُبقي «الكارتات N» تحته: عند الفاعل المقيَّد (بلا
    // reports.financial) الرصيد محجوبٌ والكارتات لا — يعمل بها يوميّاً. ولكلّ
    // المزوّدين منذ صار لايرث لنك مخزون كروت (المجموعة ② ١٨ أكتوبر)؛ والسطر
    // لا يُرسم إلّا بشارةٍ مفعّلة ([_CardsBadgeLine]) — لا «الكارتات —» لمن لا
    // كارتات له.
    final balance = balanceLocked
        ? LockedCard(
            title: 'dashboard.balance'.tr(),
            icon: LucideIcons.wallet300,
            footer: const _CardsBadgeLine(),
          )
        : _BalancePointsCard(wallet: wallet);
    final split = debtSplit != null && !debtLocked;
    final debt = debtLocked
        ? LockedCard(
            title: 'dashboard.debtors'.tr(), icon: LucideIcons.creditCard300)
        : split
            ? _MergedDebtCard(debts: debtSplit!, onTap: onOpenDebtors)
            : _DebtCard(debtors: debtors, onTap: onOpenDebtors, failed: debtFailed && debtors == null);
    if (balanceHidden || debtHidden) {
      if (balanceHidden && debtHidden) return const SizedBox.shrink();
      return balanceHidden ? debt : balance;
    }
    final tiles = walletLines != null && !balanceLocked;
    // «كل الشركات» بلا شركةٍ مختارة (٨ نوفمبر — المالك: «الرصيد شوف شون صاير! يحتاج تفكر بطريقة اخرى»): بطاقة الرصيد بعرض الصفّ،
    // خانةٌ لكلّ شركة بعمودين (علامتها وحسابها ورصيدها كبيراً)، والمدينون تحتها بعرضه — لا أسطرٌ مقصوصة في نصف بطاقة.
    // وخانات المدينين (١٠ نوفمبر) بعرض الصفّ مثلها ولو لم يصل الرصيد بعد.
    if (tiles || split) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tiles)
            _ShellCard(
              icon: LucideIcons.wallet300,
              iconAccent: AppColors.brand,
              title: '${'dashboard.balance'.tr()} — ${mergedWord('لكلّ شركة', 'لكلّ صفحة')}',
              body: MergedBalanceTiles(lines: walletLines!),
            )
          else
            balance,
          const SizedBox(height: Sp.md),
          debt,
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: balance),
          const SizedBox(width: Sp.md),
          Expanded(child: debt),
        ],
      ),
    );
  }
}

/// White card with a brand-tinted icon chip + a brand-colored balance.
/// The reward-points chip sits below, slightly muted so it doesn't
/// compete with the hero number.
class _BalancePointsCard extends StatelessWidget {
  const _BalancePointsCard({required this.wallet});
  final WalletResult? wallet;

  // getter لا حقل: القيمة theme-aware ويجب أن تُقرأ عند كل بناء
  static Color get _accent => AppColors.brand;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return _ShellCard(
      icon: LucideIcons.wallet300,
      iconAccent: _accent,
      title: 'dashboard.balance'.tr(),
      body: wallet == null
          ? _Spinner(color: _accent)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // بإشارته (المالك ١٦ نوفمبر «صلّحها»): رصيدٌ سالب في الساس (مديرٌ بالآجل، أدمن رئيسيّ) كان يُعرض رصيداً موجوداً.
                _HeroAmount(
                  amount: wallet!.balance.round(),
                  color: _accent,
                  signed: true,
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Icon(LucideIcons.star300, color: AppColors.warning, size: 12),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '${formatIQD(wallet!.points.round())} ${'dashboard.points_singular'.tr()}',
                        style: AppType.muted(color: AppColors.textMid).copyWith(
                            fontSize: 11, fontWeight: FontWeight.w500),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                // «حسابي مع الشركة» (١٤ ديسمبر): «عليك للشركة N» بنبرة سطر النقاط — حين تعطي الشركة الدين وعليه دين
                const _CompanyDebtLine(),
                // §١٢: لمن يعمل بالكارتات وحده — من الشارة العامّة لا من
                // `wallet`، فيتبع السحب من شيت التفعيل وشاشة «الكارتات» فوراً.
                const _CardsBadgeLine(),
              ],
            ),
    );
  }
}

/// «عليك للشركة N» تحت النقاط (١٤ ديسمبر — «حسابي مع الشركة»): من ملخّص الخادم ([CompanyAccountState]) حين تعطي الشركة رقم
/// «ديون مستحقة عليك» وهو فوق الصفر؛ ولا شيء غير ذلك (لا «0» ولا «تعذّر» بالرئيسيّة). النقر يفتح سجلّ الديون. لا في «كل الشركات».
class _CompanyDebtLine extends StatelessWidget {
  const _CompanyDebtLine();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<bool>(
      valueListenable: MergedMode.active,
      builder: (context, merged, _) => merged
          ? const SizedBox.shrink()
          : ValueListenableBuilder<CompanyAccountSummary?>(
              valueListenable: CompanyAccountState.summary,
              builder: (context, s, _) {
                if (s == null || !s.owesNow) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: Sp.xs),
                  child: InkWell(
                    key: const ValueKey('home-company-debt'),
                    borderRadius: BorderRadius.circular(R.sm),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CompanyAccountScreen(startOnDebts: true))),
                    child: Row(children: [
                      Icon(LucideIcons.landmark300, color: AppTone.warning.fill, size: 12),
                      const SizedBox(width: 4),
                      // الرقم لا يُقصّ (٣٢٠ × ١٫٢): المبلغ قطعةٌ واحدة (مسافةٌ لا تنكسر) والسطر ينزل لسطرٍ ثانٍ حين يضيق — لا نقاط فوق الرقم
                      Flexible(
                        child: Text(
                          tl('عليك للشركة {0}', [formatIQD(s.owed!).replaceAll(' ', '\u00A0')]),
                          key: const ValueKey('home-company-debt-text'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.muted(color: AppTone.warning.onSoft).copyWith(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}

/// سطر الكارتات من الشارة العامّة — يظهر لمن يعمل بالكارتات وحده.
class _CardsBadgeLine extends StatelessWidget {
  const _CardsBadgeLine();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<CardsBadge?>(
      valueListenable: CardsState.badge,
      builder: (context, badge, _) => (badge?.enabled ?? false)
          ? Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: _CardsLine(remaining: badge!.remaining),
            )
          : const SizedBox.shrink(),
    );
  }
}

/// «الكارتات N» تحت النقاط — مكتوبةٌ بنبرة سطر النقاط نفسها.
///
/// ⚠️ `null` = تعذّرت قراءة المخزون فتُكتب «—» لا صفراً. والصفر المقروء
/// بلون التحذير: نفاد الكارتات يوقف التفعيل بالكارت.
class _CardsLine extends StatelessWidget {
  const _CardsLine({required this.remaining});
  final int? remaining;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final n = remaining;
    final out = n == 0;
    return Row(
      children: [
        Icon(LucideIcons.ticket300,
            color: out ? AppColors.warning : AppColors.brandAccent, size: 12),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            'cards.dash_line'
                .tr(namedArgs: {'n': iso(n == null ? '—' : formatIQD(n))}),
            style: AppType.muted(color: out ? AppColors.warning : AppColors.textMid)
                .copyWith(fontSize: 11, fontWeight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _DebtCard extends StatelessWidget {
  const _DebtCard({required this.debtors, this.onTap, this.failed = false});
  final DebtorsResult? debtors;
  final VoidCallback? onTap;
  final bool failed;

  // getter لا حقل static: التوكن يعرف الوضع الليلي والحقل الثابت لا.
  static Color get _accent => AppColors.warning;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return _ShellCard(
      icon: LucideIcons.creditCard300,
      iconAccent: _accent,
      title: 'dashboard.debtors'.tr(),
      onTap: onTap,
      body: debtors == null && failed
          ? Column(
              key: const ValueKey('debt-card-failed'),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('—', style: AppType.title(color: _accent).copyWith(fontSize: 17, fontWeight: FontWeight.w700, height: 1.1)),
                const SizedBox(height: 7),
                Text(
                  tl('تعذّر جلب المشتركين'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ],
            )
          : debtors == null
          ? _Spinner(color: _accent)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // الحساب الكبير: الدين غير معروف بعد — «…» جارٍ عدّه، و«—» غير متاح؛ لا «٠ IQD».
                if (debtors!.debtsUnknown)
                  Text(
                    debtors!.debtsPending ? '…' : '—',
                    style: AppType.title(color: _accent).copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  )
                else
                  _HeroAmount(
                    amount: debtors!.total,
                    color: _accent,
                  ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Icon(LucideIcons.users300, color: AppColors.textMid, size: 12),
                    const SizedBox(width: 4),
                    // الكارت التوأم (`_BalancePointsCard`) يلفّ نصّه
                    // بـ`Flexible` وهذا لا — فيفيض حيث يقصّ الآخر.
                    // `loose` فلا فرق بصريّ حيث يتّسع أصلاً.
                    Flexible(
                      child: Text(
                        debtors!.debtsUnknown
                            ? (debtors!.debtsPending ? 'dashboard.debts_counting' : 'dashboard.debts_big_list').tr()
                            : '${debtors!.count} ${'dashboard.subscriber_singular'.tr()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.muted(color: AppColors.textMid)
                            .copyWith(fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// «المدينون — لكلّ شركة» (١٠ نوفمبر — المالك: «فصل دين الشركه بوضع الشركات» ثمّ «وهنت بالاعلى الدين الكلي
/// مجموعهن»): المجموع كبيراً أعلاه — جمع الشركات التي قُرئت ديونها، ومن خارجه بسطرٍ واحد — ثمّ خانةٌ لكلّ شركة بشبكة
/// خانات الرصيد فوقها (البطاقتان زوج). النقر كما كان: المشتركون بفلتر المدينين.
class _MergedDebtCard extends StatelessWidget {
  const _MergedDebtCard({required this.debts, this.onTap});
  final MergedDebts debts;
  final VoidCallback? onTap;

  static Color get _accent => AppColors.warning;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return _ShellCard(
      icon: LucideIcons.creditCard300,
      iconAccent: _accent,
      title: '${'dashboard.debtors'.tr()} — ${mergedWord('لكلّ شركة', 'لكلّ صفحة')}',
      onTap: onTap,
      body: Column(
        key: const ValueKey('merged-debt-card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // لا شركة دخلت المجموع ⇒ «—» لا «٠ IQD» (لا صفرٌ صامت)
          if (debts.any) ...[
            _HeroAmount(amount: debts.total, color: _accent),
            const SizedBox(height: 7),
            Row(
              children: [
                Icon(LucideIcons.users300, color: AppColors.textMid, size: 12),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${formatIQD(debts.count)} ${'dashboard.subscriber_singular'.tr()} · '
                    '${mergedWord('مجموع الشركات', 'مجموع الصفحات')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ] else
            Text(
              '—',
              style: AppType.title(color: _accent).copyWith(fontSize: 17, fontWeight: FontWeight.w700, height: 1.1),
            ),
          if (debts.left.isNotEmpty) ...[
            const SizedBox(height: Sp.xs),
            MergedDebtNote(debts: debts, fontSize: 11),
          ],
          const SizedBox(height: Sp.sm),
          MergedDebtTiles(lines: debts.lines),
        ],
      ),
    );
  }
}

/// Shared shell — icon chip on the top row + a title, body below.
/// Keeps the dashboard's cards visually uniform.
class _ShellCard extends StatelessWidget {
  const _ShellCard({
    required this.icon,
    required this.iconAccent,
    required this.title,
    required this.body,
    this.onTap,
  });

  final IconData icon;
  final Color iconAccent;
  final String title;
  final Widget body;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return LookPress(child: Look.shadowed(radius: R.lg, child: Material(
      color: Look.materialFill(AppColors.card),
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        child: Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: Look.decor(BoxDecoration(
            borderRadius: BorderRadius.circular(R.lg),
            // بلا ظلّ: المخطّط يفصل بالحدود لا بالارتفاع، والظلّ الأسود
            // على سطح #0E1512 لا يُنتج شيئاً فيضيع الفصل الذي كان يوفّره.
            border: Border.all(color: AppColors.border),
          ), shadow: false, inner: true),
          child: _buildBody(),
        ),
      ),
    )));
  }

  Widget _buildBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: iconAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Icon(icon, color: iconAccent, size: 14),
            ),
            const SizedBox(width: Sp.sm),
            Text(
              title,
              style: AppType.label(color: AppColors.textMid)
                  .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: Sp.sm),
        body,
      ],
    );
  }
}

/// Hero IQD amount — large weight + the accent color, with the 'IQD'
/// suffix in a smaller, muted gray.
class _HeroAmount extends StatelessWidget {
  const _HeroAmount({required this.amount, required this.color, this.signed = false});
  final int amount;
  final Color color;

  /// الرقم بإشارته وبلون الخطأ حين يكون سالباً (الرصيد). الديون مجاميعُ موجبة فتبقى كما هي.
  final bool signed;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            signed ? formatIQDSigned(amount) : formatIQD(amount),
            // رقمٌ بإشارته يُرسم LTR — وإلّا قفز الناقص يمين الرقم في السطر العربيّ. (لا محارف عزل هنا: تُطيل السطر في
            // بطاقةٍ ارتفاعها محسوب.)
            textDirection: signed ? ui.TextDirection.ltr : null,
            style: AppType.title(color: signed && amount < 0 ? AppColors.error : color).copyWith(
              fontSize: Look.num(17),
              fontWeight: FontWeight.w700,
              height: 1.1,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            kCurrencyCode,
            style: AppType.muted(color: AppColors.textLow)
                .copyWith(fontSize: 10.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SizedBox(
      height: 22,
      width: 22,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: color,
      ),
    );
  }
}
