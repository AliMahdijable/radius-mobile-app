import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../api/app_status_api.dart';
import '../core/util/format.dart';
import '../core/widgets/app_sheet.dart';
import '../models/subscriber.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// «حالة تطبيق المشترك» للوكيل (١٠ ديسمبر ٢٠٢٦ — المالك: «… حتى الوكيل يعرف يامشترك مفعل شعارات بالتطبيق ووضعه تمام»): أربعة
/// أماكن بحساب التبليغات نفسه ([AppStatusStore]) — بطاقةٌ بصفحة المشترك، وفلترٌ ثانٍ بالقائمة، و«عرض الأسماء» تحت قناة الإرسال،
/// وبطاقة «تطبيق مشتركيك» ببوّابة المشترك. هادئة: نقطةٌ صغيرة باللون للحال وحدها.

String appStateText(AppState s) => switch (s) {
      AppState.on => tl('الإشعارات تعمل'),
      AppState.off => tl('الإشعارات متوقّفة بهاتفه'),
      AppState.old => tl('نسخة قديمة — لا نعرف حالة الإشعارات'),
      AppState.none => tl('ليس لديه التطبيق'),
    };

String appStateLabel(AppState s) => switch (s) {
      AppState.on => tl('تعمل'),
      AppState.off => tl('متوقّفة'),
      AppState.old => tl('نسخة قديمة'),
      AppState.none => tl('بلا تطبيق'),
    };

Color appStateColor(AppState s) => switch (s) {
      AppState.on => AppColors.success,
      AppState.off => AppColors.warning,
      AppState.old => AppColors.textMid.withValues(alpha: 0.45),
      AppState.none => AppColors.textMid.withValues(alpha: 0.3),
    };

/// «فتحه اليوم» · «فتحه أمس» · «فتحه قبل يومين / 3 أيام / 11 يوماً» — أيّام بغداد، والعدد بتمييزه الصحيح ([arDays]).
String? appSeenText(DateTime? seen, {DateTime? now}) {
  if (seen == null) return null;
  int day(DateTime t) => (t.toUtc().millisecondsSinceEpoch + 3 * 3600000) ~/ 86400000;
  final d = day(now ?? DateTime.now()) - day(seen);
  if (d <= 0) return tl('فتحه اليوم');
  if (d == 1) return tl('فتحه أمس');
  return tl('فتحه قبل {0}', [arDays(d)]);
}

String appDevicesText(AppStatusEntry e) => [
      if (e.android > 0) e.android > 1 ? tl('أندرويد {0}', ['${e.android}']) : tl('أندرويد'),
      if (e.iphone > 0) e.iphone > 1 ? tl('آيفون {0}', ['${e.iphone}']) : tl('آيفون'),
    ].join(' + ');

Widget _dot(AppState s, {double size = 8}) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: appStateColor(s), shape: BoxShape.circle),
    );

/// لون نقطة الحال فوق بطاقة الهويّة الخضراء (طبقات on-brand الثابتة): تعمل نعناعيّ · متوقّفة ذهبيّ هادئ · نسخة قديمة باهت؛
/// وبلا تطبيق ⇒ null (لا نقطة — الهاتف باهتٌ وحده).
Color? appStateOnBrandColor(AppState s) => switch (s) {
      AppState.on => AppColors.onBrandMint,
      AppState.off => AppColors.onBrandWarn,
      AppState.old => AppColors.onBrandTertiary,
      AppState.none => null,
    };

/// نصّ الرمز حين يُنقر — سطران: «تطبيق MyServices: الإشعارات تعمل» ثمّ «فتحه أمس · أندرويد» (وبلا تطبيق سطرٌ واحد).
String appStatusTip(AppState s, AppStatusEntry? e) {
  final extra = e == null ? '' : [appSeenText(e.seen), appDevicesText(e)].whereType<String>().where((x) => x.isNotEmpty).join(' · ');
  final head = '${tl('تطبيق MyServices:')} ${appStateText(s)}';
  return extra.isEmpty ? head : '$head\n$extra';
}

/// صفحة المشترك: رمزٌ صغير ببطاقة الهويّة — بسطر الهاتف (وبتذييلها لمن لا هاتف له): هاتفٌ ونقطةٌ بلون الحال، وبلا تطبيق هاتفٌ
/// باهتٌ بلا نقطة؛ النقرة تُظهر «تطبيق MyServices: الحال · آخر فتح · أجهزته». لا شيء ولا فراغ إن لم يُفتح المفتاح لصفحته.
///
/// كان بطاقةً كاملة تحت صفّ الإجراءات (١٠ ديسمبر صباحاً): سطرٌ واحد بحجم بطاقة، وفراغها فوقها وحده فالتصقت بـ«معلومات الجهاز» —
/// المالك (١٠ ديسمبر عصراً، بلقطة): «شنو هذا متصلاق؟ … حاول تقلها اكثر حتى لو تسويها برمز ليش هيج مستهلك مساحه».
class AppStatusIcon extends StatefulWidget {
  const AppStatusIcon({super.key, required this.idx, this.companyKey, this.size = 16, this.padding = EdgeInsetsDirectional.zero});
  final String? idx;

  /// «كل الشركات» (١١ ديسمبر — الدفعة هـ): صفّ شركةٍ بمفتاحها ⇒ حاله من لقطة **شركته** ([AppStatusStore.loadCompany] — طلبٌ موجَّه)،
  /// لا من لقطة المفتوحة (الرقم نفسه فيها مشتركٌ آخر). null = الصفحة المفتوحة كما كان.
  final String? companyKey;
  final double size;

  /// فراغه عن جاره — يُرسم معه فقط، فلا يبقى فراغٌ حين لا يظهر.
  final EdgeInsetsDirectional padding;

  @override
  State<AppStatusIcon> createState() => _AppStatusIconState();
}

class _AppStatusIconState extends State<AppStatusIcon> {
  @override
  void initState() {
    super.initState();
    final key = widget.companyKey;
    if (key == null) {
      AppStatusStore.load();
    } else {
      AppStatusStore.loadCompany(key);
    }
  }

  @override
  void didUpdateWidget(covariant AppStatusIcon old) {
    super.didUpdateWidget(old);
    final key = widget.companyKey;
    if (key != null && key != old.companyKey) AppStatusStore.loadCompany(key);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode) — لون الفقاعة
    final key = widget.companyKey;
    if (key != null) {
      // لقطة شركة الصفّ وحدها — قبل وصولها (أو شركةٌ لا تُسأل) لا رمز ولا فراغ
      return ValueListenableBuilder<int>(
        valueListenable: AppStatusStore.companyTick,
        builder: (context, _, __) => _icon(AppStatusStore.ofCompany(key) ?? AppStatusSnapshot.disabled),
      );
    }
    return ValueListenableBuilder<AppStatusSnapshot>(
      valueListenable: AppStatusStore.current,
      builder: (context, snap, _) => _icon(snap),
    );
  }

  Widget _icon(AppStatusSnapshot snap) {
    if (!snap.enabled || widget.idx == null) return const SizedBox.shrink();
    final s = snap.stateOf(widget.idx);
    final dot = appStateOnBrandColor(s);
    return Padding(
      padding: widget.padding,
      child: Tooltip(
        key: const ValueKey('sub-app-status'),
        message: appStatusTip(s, snap.entries[widget.idx!.trim()]),
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 4),
        // فقاعةٌ بخطّ التطبيق ولونٍ معكوس (داكنة نهاراً، فاتحة ليلاً) بعيدة عن حافّتي الشاشة — لا شريط Material الرماديّ العريض.
        margin: const EdgeInsets.symmetric(horizontal: Sp.xxl),
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: BoxDecoration(color: AppColors.textHi, borderRadius: BorderRadius.circular(R.md)),
        textStyle: AppType.body(color: AppColors.surface).copyWith(fontWeight: FontWeight.w600),
        textAlign: TextAlign.start,
        child: SizedBox.square(
          dimension: widget.size + 4,
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            Icon(LucideIcons.smartphone300,
                size: widget.size, color: s == AppState.none ? AppColors.onBrandTertiary : AppColors.onBrandStrong),
            if (dot != null)
              PositionedDirectional(
                top: -1,
                end: -1,
                child: Container(
                  key: const ValueKey('sub-app-dot'),
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: dot,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.brandSurface, width: 1.5),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// جدول المشتركين بالحاسبة (١١ ديسمبر — بدل الشريط فوق القائمة): هاتفٌ رفيع بجانب الاسم ونقطةٌ بلون الحال — لمن عنده التطبيق وحده
/// (بلا تطبيق ⇒ لا شيء ولا فراغ)؛ النقرة فقاعة الحال وآخر فتحٍ وأجهزته كرمز صفحة المشترك ([AppStatusIcon]). صورة الحساب بالجدول
/// عليها نقطة «متّصل» أصلاً، فالرمز بجانب الاسم لا عليها. كرت الهاتف بشارةٍ على مربّع الحالة ([AppStatusTileBadge]).
class AppStatusMark extends StatelessWidget {
  const AppStatusMark({super.key, required this.idx, this.companyKey});
  final String? idx;

  /// «كل الشركات» (٢١ ديسمبر): صفّ شركةٍ بمفتاحها ⇒ حاله من لقطة **شركته** ([AppStatusStore.ofCompany])؛ null ⇒ المفتوحة كما كان.
  final String? companyKey;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return appStatusSnapBuilder(
      companyKey,
      (context, snap) {
        if (!snap.enabled || idx == null) return const SizedBox.shrink();
        final s = snap.stateOf(idx);
        if (s == AppState.none) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsetsDirectional.only(start: 6),
          child: Tooltip(
            key: const ValueKey('sub-app-mark'),
            message: appStatusTip(s, snap.entries[idx!.trim()]),
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 4),
            margin: const EdgeInsets.symmetric(horizontal: Sp.xxl),
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            decoration: BoxDecoration(color: AppColors.textHi, borderRadius: BorderRadius.circular(R.md)),
            textStyle: AppType.body(color: AppColors.surface).copyWith(fontWeight: FontWeight.w600),
            textAlign: TextAlign.start,
            child: SizedBox.square(
              dimension: 19,
              child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                Icon(LucideIcons.smartphone300,
                    size: 16, color: AppColors.textMid, semanticLabel: '${tl('تطبيق MyServices:')} ${appStateLabel(s)}'),
                PositionedDirectional(
                  top: -1,
                  end: -1,
                  child: Container(
                    key: ValueKey('sub-app-mark-${s.name}'),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: s == AppState.old ? AppColors.textLow : appStateColor(s),
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.surface, width: 1.4),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// كرت المشترك بالقائمة (١١ ديسمبر — المالك بلقطة الشريط فوق القائمة: «هاي لو تحقنا بكارت المشترك مو افضل … تخليها بشكل رمز بكل
/// مشترك وتضيفها بالفلاتر … هنا ماخذه مساحه كبيره»، ثمّ بين شكلين بالصور: «ب التصميم اجمل ابدي بي»): شارةٌ دائريّة صغيرة على الزاوية
/// الخارجيّة لمربّع الحالة — هاتفٌ بلون الحال داخل دائرةٍ بلون السطح، بالمكان نفسه بكلّ كرت (يُمسح بالعين نزولاً، والاسم الطويل لا يزيحه)؛
/// بلا تطبيق ⇒ لا شيء؛ النقرة فقاعة الحال. «كل الشركات» (٢١ ديسمبر): صفّ شركةٍ بمفتاحها ⇒ لقطة شركته ([companyKey]).
/// [child] مربّع الحالة نفسه.
class AppStatusTileBadge extends StatelessWidget {
  const AppStatusTileBadge({super.key, required this.idx, required this.child, this.companyKey});
  final String? idx;
  final Widget child;

  /// مفتاح شركة الصفّ — null ⇒ المفتوحة كما كان.
  final String? companyKey;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return appStatusSnapBuilder(
      companyKey,
      (context, snap) {
        final s = !snap.enabled || idx == null ? AppState.none : snap.stateOf(idx);
        if (s == AppState.none) return child;
        final c = s == AppState.old ? AppColors.textLow : appStateColor(s);
        return Stack(clipBehavior: Clip.none, children: [
          child,
          // الزاوية الخارجيّة (حافّة الكرت) — بعيداً عن «غير متصل» واليوزر
          PositionedDirectional(
            bottom: -5,
            start: -5,
            child: Tooltip(
              key: const ValueKey('sub-app-mark'),
              message: appStatusTip(s, snap.entries[idx!.trim()]),
              triggerMode: TooltipTriggerMode.tap,
              showDuration: const Duration(seconds: 4),
              margin: const EdgeInsets.symmetric(horizontal: Sp.xxl),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(color: AppColors.textHi, borderRadius: BorderRadius.circular(R.md)),
              textStyle: AppType.body(color: AppColors.surface).copyWith(fontWeight: FontWeight.w600),
              textAlign: TextAlign.start,
              child: Container(
                key: ValueKey('sub-app-mark-${s.name}'),
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: c, width: 1.4),
                ),
                child: Icon(LucideIcons.smartphone300, size: 12, color: c,
                    semanticLabel: '${tl('تطبيق MyServices:')} ${appStateLabel(s)}'),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

/// لقطة [companyKey] (null ⇒ المفتوحة) لرمزٍ يُعاد رسمه معها: المفتوحة بـ[AppStatusStore.current]، والشركة بـ[AppStatusStore.companyTick].
Widget appStatusSnapBuilder(String? companyKey, Widget Function(BuildContext context, AppStatusSnapshot snap) build) {
  if (companyKey == null) {
    return ValueListenableBuilder<AppStatusSnapshot>(
      valueListenable: AppStatusStore.current,
      builder: (context, snap, _) => build(context, snap),
    );
  }
  return ValueListenableBuilder<int>(
    valueListenable: AppStatusStore.companyTick,
    builder: (context, _, __) => build(context, AppStatusStore.ofCompany(companyKey) ?? AppStatusSnapshot.disabled),
  );
}

/// [appStateCounts] لصفوفٍ قد تكون من شركاتٍ عدّة («كل الشركات»، ٢١ ديسمبر): كلّ صفٍّ بلقطة شركته، وصفٌّ بلا لقطةٍ مفعّلة خارج العدّ.
Map<AppState, int> appStateCountsFor(Iterable<Subscriber> rows) {
  final out = {for (final s in AppState.values) s: 0};
  for (final r in rows) {
    if (!AppStatusStore.knownFor(r)) continue;
    final s = AppStatusStore.stateFor(r);
    out[s] = out[s]! + 1;
  }
  return out;
}

/// عدد مشتركي كلّ حال بين [rows] — لورقة «تصفية القائمة» وقائمة الحاسبة.
Map<AppState, int> appStateCounts(Iterable<Subscriber> rows, AppStatusSnapshot snap) {
  final out = {for (final s in AppState.values) s: 0};
  for (final r in rows) {
    final s = snap.stateOf(r.idx);
    out[s] = out[s]! + 1;
  }
  return out;
}

/// القائمة: «تطبيق MyServices: تعمل · متوقّفة · نسخة قديمة · بلا تطبيق» بعدد كلٍّ — نقرةٌ تصفّي، والثانية تلغي.
/// (١١ ديسمبر: انتقل من فوق القائمة إلى ورقة «تصفية القائمة» وقائمة الحاسبة؛ الشريط باقٍ لمن يحتاجه.)
class AppStatusFilterBar extends StatelessWidget {
  const AppStatusFilterBar({super.key, required this.rows, required this.snap, required this.value, required this.onChanged});
  final List<Subscriber> rows;
  final AppStatusSnapshot snap;
  final AppState? value;
  final ValueChanged<AppState?> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final counts = {for (final s in AppState.values) s: 0};
    for (final r in rows) {
      final s = snap.stateOf(r.idx);
      counts[s] = counts[s]! + 1;
    }
    return Padding(
      key: const ValueKey('app-status-filter'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.xs, Sp.lg, Sp.sm),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.smartphone300, size: 14, color: AppColors.textMid),
            const SizedBox(width: 4),
            Text(tl('تطبيق MyServices:'), style: AppType.muted(color: AppColors.textMid)),
          ]),
          for (final s in AppState.values)
            Material(
              color: value == s ? AppColors.brand.withValues(alpha: 0.1) : AppColors.surface,
              shape: StadiumBorder(side: BorderSide(color: value == s ? AppColors.brand : AppColors.border)),
              child: InkWell(
                key: ValueKey('app-filter-${s.name}'),
                customBorder: const StadiumBorder(),
                onTap: () => onChanged(value == s ? null : s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    _dot(s, size: 6),
                    const SizedBox(width: 5),
                    Text(appStateLabel(s),
                        style: AppType.muted(color: value == s ? AppColors.brand : AppColors.textHi)
                            .copyWith(fontWeight: value == s ? FontWeight.w700 : FontWeight.w500)),
                    const SizedBox(width: 5),
                    Text('${counts[s]}',
                        textDirection: TextDirection.ltr,
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// قائمة يوزرات مشتركي حالٍ وآخر فتحٍ لكلٍّ — من «عرض الأسماء» بالتبليغات ومن بطاقة «تطبيق مشتركيك».
Future<void> showAppStatusListSheet(BuildContext context, AppState state) async {
  await AppStatusStore.load();
  if (!context.mounted) return;
  final list = AppStatusStore.current.value.listOf(state)
    ..sort((a, b) => (b.seen?.millisecondsSinceEpoch ?? 0).compareTo(a.seen?.millisecondsSinceEpoch ?? 0));
  await showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    barrierColor: AppColors.scrim,
    builder: (c) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.75),
        child: Column(
          key: const ValueKey('app-status-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xs),
              child: Row(children: [
                _dot(state, size: 10),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text('${appStateText(state)} (${list.length})',
                      style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.md),
              child: Text(
                state == AppState.off
                    ? tl('عندهم التطبيق لكن الإشعارات مطفأة بهواتفهم — تصلهم التبليغات بالصندوق بلا تنبيه. الحال حسب آخر مرّة فتحوا التطبيق.')
                    : tl('الحال حسب آخر مرّة فتح المشترك التطبيق.'),
                style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
              ),
            ),
            Flexible(
              child: list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(Sp.xl),
                      child: Text(tl('لا أحد'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
                      itemCount: list.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: AppColors.border),
                      itemBuilder: (_, i) {
                        final e = list[i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.md),
                          child: Row(children: [
                            Expanded(
                              child: Text(e.label ?? e.idx,
                                  textDirection: TextDirection.ltr,
                                  textAlign: TextAlign.end,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.subtitle(color: AppColors.textHi)),
                            ),
                            const SizedBox(width: Sp.md),
                            Text(appSeenText(e.seen) ?? '', style: AppType.muted(color: AppColors.textMid)),
                          ]),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// «بوّابة المشترك»: «تطبيق مشتركيك» — تعمل · متوقّفة · نسخة قديمة، ونقرةٌ تفتح يوزراتهم.
class AppStatusSummaryCard extends StatefulWidget {
  const AppStatusSummaryCard({super.key});

  @override
  State<AppStatusSummaryCard> createState() => _AppStatusSummaryCardState();
}

class _AppStatusSummaryCardState extends State<AppStatusSummaryCard> {
  @override
  void initState() {
    super.initState();
    AppStatusStore.load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<AppStatusSnapshot>(
      valueListenable: AppStatusStore.current,
      builder: (context, snap, _) {
        if (!snap.enabled) return const SizedBox.shrink();
        Widget tile(AppState s, int n) => Expanded(
              child: Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(R.md),
                  side: BorderSide(color: AppColors.border),
                ),
                child: InkWell(
                  key: ValueKey('app-summary-${s.name}'),
                  borderRadius: BorderRadius.circular(R.md),
                  onTap: () => showAppStatusListSheet(context, s),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        _dot(s),
                        const SizedBox(width: 5),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(appStateLabel(s), maxLines: 1, style: AppType.muted(color: AppColors.textMid)),
                          ),
                        ),
                      ]),
                      const SizedBox(height: Sp.xs),
                      Text('$n',
                          textDirection: TextDirection.ltr,
                          style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 19)),
                    ]),
                  ),
                ),
              ),
            );
        return Container(
          key: const ValueKey('app-status-summary'),
          margin: const EdgeInsets.only(top: Sp.lg),
          padding: const EdgeInsets.all(Sp.lg),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          )),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(LucideIcons.smartphone300, size: 16, color: AppColors.brand),
              const SizedBox(width: Sp.xs),
              Expanded(
                child: Text(tl('تطبيق مشتركيك'),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 14)),
              ),
              Text(tl('{0} عندهم التطبيق', ['${snap.total}']), style: AppType.muted(color: AppColors.textMid)),
            ]),
            const SizedBox(height: Sp.md),
            Row(children: [
              tile(AppState.on, snap.on),
              const SizedBox(width: Sp.sm),
              tile(AppState.off, snap.off),
              const SizedBox(width: Sp.sm),
              tile(AppState.old, snap.old),
            ]),
            const SizedBox(height: Sp.sm),
            Text(
              tl('الحال حسب آخر مرّة فتح المشترك التطبيق. «نسخة قديمة» لا تبلّغنا بحالها — تُعرف حين يحدّث التطبيق ويفتحه.'),
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
            ),
          ]),
        );
      },
    );
  }
}

/// تحت سطر «N من اللي عدهم التطبيق إشعارات هاتفهم متوقّفة» بقناة الإرسال: «عرض الأسماء» — لمن فُتح له المفتاح وحده (السطر نفسه كما كان).
/// يقرأ اللقطة المشتركة ولا يطلبها: شاشة التبليغات تطلبها عند فتحها ([AppStatusStore.load]).
class AppOffNamesButton extends StatelessWidget {
  const AppOffNamesButton({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<AppStatusSnapshot>(
      valueListenable: AppStatusStore.current,
      builder: (context, snap, _) {
        if (!snap.enabled || snap.off == 0) return const SizedBox.shrink();
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('app-off-names'),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.warning,
              padding: const EdgeInsets.symmetric(horizontal: Sp.xs),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => showAppStatusListSheet(context, AppState.off),
            icon: const Icon(LucideIcons.users300, size: 15),
            label: Text(tl('عرض الأسماء'), style: AppType.muted(color: AppColors.warning).copyWith(fontWeight: FontWeight.w700)),
          ),
        );
      },
    );
  }
}
