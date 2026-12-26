import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../api/setup_guide_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../app_modules.dart';
import '../employees/employees_screen.dart';
import '../expenses/expenses_screen.dart';
import '../packages/packages_screen.dart';
import '../portal_settings/portal_settings_screen.dart';
import '../shell_nav.dart';
import '../telegram/telegram_screen.dart';
import '../whatsapp/whatsapp_schedules_screen.dart';
import '../whatsapp/whatsapp_status_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

export '../../api/setup_guide_api.dart' show SetupGuideData, SetupStep, SetupStepId, SetupStepState;

/// «جهّز حسابك» (٢٩ نوفمبر — المالك: «الوكلاء اغلبهم… مجاي يعرف الميزات الرئيسية… نسويلهم خطوات الاعدادات… يقودهم يكملون
/// الاشياء الاساسية»، ثمّ «يكدر يختطى الخطوة… ميريد يربط واتساب نضيفله تلي كرام»).
///
/// كارتٌ بأوّل الرئيسيّة: كم خطوةً تمّت من السبع، وشريط تقدّم، والخطوة الجاية بزرّها. «كلّ الخطوات» يفتح ورقةً بالسبع: كلّ خطوةٍ
/// تتعلّم «تمّت» وحدها من حال الحساب (لا علامةٌ يضعها الوكيل)، وكلّ خطوةٍ تُتخطّى وترجع. قناة الرسائل: واتساب **أو** تلغرام —
/// أيّهما يكفي. الكارت يختفي حين لا يبقى شيء (كلّها تمّت أو تُخطّيت) أو حين يخفيه الوكيل.
///
/// الحال من الخادم ([SetupGuideApi]) يحمّلها الرئيسيّة لمدير الصفحة ([SetupGuideState.load]) — مطفأٌ للصفحة أو تعذّر ⇒ لا كارت.
/// الخطوات التي لا ينطبق قسمها على الشركة (أقسامها بصلاحيّاتها — [setupStepApplies]) لا تُعرض ولا تُعدّ.

/// هل قسم الخطوة ظاهرٌ لهذه الشركة؟ (كبطاقات «قوائم أخرى» نفسها: قسمٌ غير متاح لا خطوة له)
bool Function(SetupStepId) setupStepAppliesNow() {
  final mods = {for (final m in buildAppModules()) if (m.unavailable == null) m.id};
  return (id) => switch (id) {
        SetupStepId.channel || SetupStepId.autoMessages => mods.contains('comms'),
        SetupStepId.prices => mods.contains('packages'),
        SetupStepId.agentCode => mods.contains('portal'),
        SetupStepId.devices => true,
        SetupStepId.employees => mods.contains('employees'),
        SetupStepId.expenses => mods.contains('expenses'),
      };
}

/// حال «جهّز حسابك» للجلسة. null ⇒ لا كارت.
class SetupGuideState {
  SetupGuideState._();
  static final data = ValueNotifier<SetupGuideData?>(null);
  static final hidden = ValueNotifier<bool>(false);

  /// ما ينطبق من الخطوات (يضعه المحمِّل — الاختبارات تتركه null فتُعرض كلّها).
  static bool Function(SetupStepId)? applies;

  static void apply(SetupGuideReply? r) {
    if (r == null || !r.enabled) {
      data.value = null;
      return;
    }
    final d = SetupGuideData(r.steps);
    final a = applies;
    data.value = a == null ? d : d.only(a);
    hidden.value = r.hidden;
  }

  /// من الخادم. [fresh]: رجع من شاشة خطوة.
  static Future<void> load({bool fresh = false}) async => apply(await SetupGuideApi.fetch(fresh: fresh));

  static Future<bool> _put(Map<String, Object> body) async {
    final r = await SetupGuideApi.update(body);
    if (r != null) apply(r);
    return r != null;
  }

  static Future<bool> skip(SetupStepId id) => _put({'skip': id.name});
  static Future<bool> unskip(SetupStepId id) => _put({'unskip': id.name});

  /// الإخفاء يظهر أثره فوراً، ويرجع كما كان إن تعذّر الحفظ.
  static Future<bool> setHidden(bool v) async {
    final was = hidden.value;
    hidden.value = v;
    final ok = await _put({'hidden': v});
    if (!ok) hidden.value = was;
    return ok;
  }

  /// تبديل الصفحة/الخروج: لا كارت صفحةٍ سابقة ولو لحظة.
  static void clear() {
    data.value = null;
    hidden.value = false;
  }

  @visibleForTesting
  static void reset() {
    clear();
    applies = null;
  }
}

/// زرّ الخطوة: يفتح شاشتها، وحين يرجع منها تُقرأ الحال من جديد (تمّت؟). الأجهزة تبويبٌ لا شاشة.
Future<void> openSetupStep(BuildContext context, SetupStepId id, {bool telegram = false}) async {
  final nav = Navigator.of(context);
  final Widget page;
  switch (id) {
    case SetupStepId.channel:
      page = telegram ? const TelegramScreen() : const WhatsAppStatusScreen();
    case SetupStepId.autoMessages:
      page = const WhatsAppSchedulesScreen();
    case SetupStepId.prices:
      page = const PackagesScreen();
    case SetupStepId.agentCode:
      page = PortalSettingsScreen.mergedPage();
    case SetupStepId.devices:
      // تبويب الأجهزة: الورقة (إن فُتحت) تُغلق أوّلاً
      nav.popUntil((r) => r.isFirst);
      ShellNav.openTab(ShellNav.tabDevices);
      return;
    case SetupStepId.employees:
      page = const EmployeesScreen();
    case SetupStepId.expenses:
      page = ExpensesScreen.mergedPage();
  }
  await nav.push(MaterialPageRoute<void>(builder: (_) => page));
  await SetupGuideState.load(fresh: true);
}

/// تخطّي/رجوع خطوة — وإن تعذّر الحفظ سطرٌ يقول ذلك.
Future<void> _setSkip(BuildContext context, SetupStepId id, bool skip) async {
  final m = ScaffoldMessenger.maybeOf(context);
  final ok = skip ? await SetupGuideState.skip(id) : await SetupGuideState.unskip(id);
  if (!ok) m?.showSnackBar(SnackBar(content: Text(tl('تعذّر الحفظ — أعد المحاولة'), style: AppType.body(color: AppColors.onBrand))));
}

@immutable
class SetupStepInfo {
  const SetupStepInfo(this.title, this.why, this.icon, this.tone, this.action);
  final String title;
  final String why;
  final IconData icon;
  final AppTone tone;

  /// زرّ الخطوة (قناة الرسائل: زرّان، واتساب وتلغرام).
  final String action;
}

Map<SetupStepId, SetupStepInfo> get kSetupSteps => _kSetupStepsTl.value;
final _kSetupStepsTl = TlMemo<Map<SetupStepId, SetupStepInfo>>(() => {
  SetupStepId.channel: SetupStepInfo(
    tl('قناة رسائل المشتركين'),
    tl('ليصل المشترك تنبيه الانتهاء والدين والوصل — يكفي واتساب أو تلغرام. وللواتساب رقمٌ قديم عليه محادثات أفضل: الجديد يفصله واتساب كثيراً في أسبوعه الأوّل'),
    LucideIcons.messagesSquare300,
    AppTone.success,
    tl('اربط'),
  ),
  SetupStepId.autoMessages: SetupStepInfo(
    tl('الرسائل التلقائيّة'),
    tl('تنبيه قرب الانتهاء وتذكير الدين يطلعن وحدهن كل يوم'),
    LucideIcons.bellRing300,
    AppTone.warning,
    tl('فعّلها'),
  ),
  SetupStepId.prices: SetupStepInfo(
    tl('أسعار البيع للباقات'),
    tl('لتظهر أرباحك صحيحةً في التقارير ويعرف موظّفك السعر'),
    LucideIcons.tag300,
    AppTone.brand,
    tl('حدّد الأسعار'),
  ),
  SetupStepId.agentCode: SetupStepInfo(
    tl('رمز الوكيل لتطبيق المشترك'),
    tl('يدخل مشتركوك تطبيق MyServices فيرون اشتراكهم ويسدّدون ديونهم'),
    LucideIcons.qrCode300,
    AppTone.info,
    tl('اعرض الرمز'),
  ),
  SetupStepId.devices: SetupStepInfo(
    tl('أجهزة الشبكة'),
    tl('أضف المايكروتك والأبراج ليصلك إشعار إذا انقطع جهاز'),
    LucideIcons.router300,
    AppTone.brand,
    tl('أضف جهاز'),
  ),
  SetupStepId.employees: SetupStepInfo(
    tl('الموظّفين'),
    tl('كل موظّف بحسابه وصلاحيّاته، وعمليّاته تنحسب عليه'),
    LucideIcons.users300,
    AppTone.info,
    tl('أضف موظّف'),
  ),
  SetupStepId.expenses: SetupStepInfo(
    tl('المصاريف'),
    tl('سجّل مصاريفك ليظهر صافي ربحك صحيحاً'),
    LucideIcons.wallet300,
    AppTone.danger,
    tl('سجّل مصروف'),
  ),
});

/// «3 تمّت · تخطّيت 1 · باقي 3».
String setupProgressLine(SetupGuideData d) {
  final parts = <String>[tl('{0} من {1} تمّت', [d.done, d.total])];
  if (d.skipped > 0) parts.add(tl('تخطّيت {0}', [d.skipped]));
  if (d.left > 0) parts.add(d.left == 1 ? tl('باقي خطوة') : tl('باقي {0}', [d.left]));
  return parts.join(' · ');
}

// ═══════════════════════════════ كارت الرئيسيّة ═══════════════════════════════

class SetupGuideCard extends StatelessWidget {
  const SetupGuideCard({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SetupGuideState.hidden,
      builder: (_, hidden, __) => ValueListenableBuilder<SetupGuideData?>(
        valueListenable: SetupGuideState.data,
        builder: (context, d, _) {
          if (hidden || d == null || d.left == 0) return const SizedBox.shrink();
          return Padding(padding: const EdgeInsets.only(bottom: Sp.md), child: _Card(data: d));
        },
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.data});
  final SetupGuideData data;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final next = data.next!;
    final info = kSetupSteps[next.id]!;
    return Container(
      key: const ValueKey('setup-card'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.xs),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.brandSoftBorder),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _IconBox(icon: LucideIcons.listChecks300, tone: AppTone.brand, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tl('جهّز حسابك'), style: AppType.cardTitleBold(color: AppColors.textHi)),
                    const SizedBox(height: 2),
                    Text(setupProgressLine(data), key: const ValueKey('setup-progress'), style: AppType.muted(color: AppColors.textMid)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          _ProgressBar(data: data),
          const SizedBox(height: Sp.md),
          // الخطوة الجاية: اسمها وسببها وزرّها
          Container(
            key: const ValueKey('setup-next'),
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.lg)),
            child: Row(
              children: [
                _IconBox(icon: info.icon, tone: info.tone, size: 34),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tl('الخطوة الجاية'), style: AppType.micro(color: AppColors.textLow)),
                      Text(info.title, style: AppType.bodyBold(color: AppColors.textHi)),
                    ],
                  ),
                ),
                const SizedBox(width: Sp.sm),
                _SmallButton(
                  key: const ValueKey('setup-start'),
                  label: tl('ابدأ'),
                  tone: AppTone.brand,
                  filled: true,
                  // القناة لها طريقان (واتساب أو تلغرام) ⇒ الورقة تعرضهما؛ وغيرها يفتح شاشته مباشرةً
                  onTap: () => next.id == SetupStepId.channel ? showSetupGuideSheet(context) : openSetupStep(context, next.id),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.xs),
          Row(
            children: [
              _LinkButton(
                key: const ValueKey('setup-all'),
                label: tl('كلّ الخطوات'),
                icon: LucideIcons.list300,
                color: AppColors.brand,
                bold: true,
                onTap: () => showSetupGuideSheet(context),
              ),
              const Spacer(),
              _LinkButton(
                key: const ValueKey('setup-skip-next'),
                label: tl('تخطّاها'),
                color: AppColors.textMid,
                onTap: () => _setSkip(context, next.id, true),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// شريطٌ بثلاث قطع: ما تمّ (أخضر) · ما تُخطّي (رماديّ) · الباقي.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.data});
  final SetupGuideData data;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.pill),
      child: SizedBox(
        height: 8,
        // stretch: صندوق اللون بلا ابن داخل صفٍّ ارتفاعه صفر (فخّ «تقارير الأرصدة») — الطول من الشريط نفسه
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (data.done > 0) Expanded(flex: data.done, child: ColoredBox(color: AppColors.success)),
            if (data.skipped > 0) Expanded(flex: data.skipped, child: ColoredBox(color: AppColors.borderStrong)),
            if (data.left > 0) Expanded(flex: data.left, child: ColoredBox(color: AppColors.surfaceInput)),
          ],
        ),
      ),
    );
  }
}

class _IconBox extends StatelessWidget {
  const _IconBox({required this.icon, required this.tone, this.size = 36});
  final IconData icon;
  final AppTone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tone.softBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: tone.softBorder),
      ),
      child: Icon(icon, size: size * 0.5, color: tone.fill),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({super.key, required this.label, required this.tone, this.icon, this.filled = false, required this.onTap});
  final String label;
  final AppTone tone;
  final IconData? icon;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = filled ? AppColors.onBrand : tone.fill;
    return Material(
      color: filled ? (tone == AppTone.brand ? AppColors.brand : tone.solid) : tone.softBg,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          decoration: filled
              ? null
              : BoxDecoration(borderRadius: BorderRadius.circular(R.md), border: Border.all(color: tone.softBorder)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: Sp.x6)],
              Text(label, style: AppType.labelBold(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// رابطٌ مضغوط (لا ارتفاع ٤٨ لزرّ نصّيّ — يطيل الكروت بلا داعٍ).
class _LinkButton extends StatelessWidget {
  const _LinkButton({super.key, required this.label, required this.color, this.icon, this.bold = false, required this.onTap});
  final String label;
  final Color color;
  final IconData? icon;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final style = TextButton.styleFrom(
      foregroundColor: color,
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
    final text = Text(label, style: bold ? AppType.labelBold(color: color) : AppType.label(color: color));
    return icon == null
        ? TextButton(onPressed: onTap, style: style, child: text)
        : TextButton.icon(onPressed: onTap, style: style, icon: Icon(icon, size: 16, color: color), label: text);
  }
}

/// إخفاء الكارت — ومعه «تراجع» لحظتها (أخفاه بالغلط)، والرجوع دائماً من «الإعدادات».
void hideSetupCard(BuildContext context) {
  final m = ScaffoldMessenger.maybeOf(context);
  SetupGuideState.setHidden(true);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(
    SnackBar(
      key: const ValueKey('setup-hidden-snack'),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 6),
      content: Text(tl('أُخفي «جهّز حسابك» — تعيده من «الإعدادات»'), style: AppType.body(color: AppColors.onBrand)),
      action: SnackBarAction(label: tl('تراجع'), onPressed: () => SetupGuideState.setHidden(false)),
    ),
  );
}

/// ملخّص «جهّز حسابك» داخل «جهّز حسابك وشرح الأقسام» (الإعدادات): التقدّم، و«كلّ الخطوات»، و«أظهره بالرئيسيّة».
class SetupGuideSummary extends StatelessWidget {
  const SetupGuideSummary({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SetupGuideState.hidden,
      builder: (_, hidden, __) => ValueListenableBuilder<SetupGuideData?>(
        valueListenable: SetupGuideState.data,
        builder: (context, d, _) {
          Theme.of(context); // theme-dep (dark-mode)
          final data = d ?? const SetupGuideData([]);
          return Container(
            key: const ValueKey('setup-summary'),
            padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.xs),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.brandSoftBorder),
            )),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const _IconBox(icon: LucideIcons.listChecks300, tone: AppTone.brand, size: 34),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tl('جهّز حسابك'), style: AppType.bodyBold(color: AppColors.textHi)),
                          Text(setupProgressLine(data), style: AppType.micro(color: AppColors.textMid)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.md),
                _ProgressBar(data: data),
                const SizedBox(height: Sp.xs),
                Row(
                  children: [
                    _LinkButton(
                      key: const ValueKey('setup-summary-all'),
                      label: tl('كلّ الخطوات'),
                      icon: LucideIcons.list300,
                      color: AppColors.brand,
                      bold: true,
                      onTap: () => showSetupGuideSheet(context),
                    ),
                    const Spacer(),
                    Text(tl('أظهره بالرئيسية'), style: AppType.label(color: AppColors.textMid)),
                    const SizedBox(width: Sp.xs),
                    Switch(
                      key: const ValueKey('setup-show-home'),
                      value: !hidden,
                      onChanged: (v) => SetupGuideState.setHidden(!v),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════ ورقة الخطوات ═══════════════════════════════

Future<void> showSetupGuideSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => const SetupGuideSheet(),
  );
}

class SetupGuideSheet extends StatelessWidget {
  const SetupGuideSheet({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<SetupGuideData?>(
      valueListenable: SetupGuideState.data,
      builder: (context, d, _) {
        final data = d ?? const SetupGuideData([]);
        return DesignSheet(
          header: SheetHeaderBar(
            icon: LucideIcons.listChecks300,
            title: tl('جهّز حسابك'),
            subtitle: setupProgressLine(data),
            onClose: () => Navigator.of(context).pop(),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProgressBar(data: data),
              const SizedBox(height: Sp.sm),
              Text(
                tl('كلّ خطوةٍ تُعلَّم «تمّت» تلقائيّاً حين تُنجزها. وما لا تحتاجه تخطَّه، وأعِده متى شئت.'),
                style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
              ),
              const SizedBox(height: Sp.md),
              for (var i = 0; i < data.steps.length; i++) ...[
                _StepRow(index: i + 1, step: data.steps[i]),
                const SizedBox(height: Sp.sm),
              ],
              const SizedBox(height: Sp.xs),
              ValueListenableBuilder<bool>(
                valueListenable: SetupGuideState.hidden,
                builder: (context, hidden, _) => Center(
                  child: hidden
                      ? _LinkButton(
                          key: const ValueKey('setup-show'),
                          label: tl('أظهر الكارت بالرئيسية'),
                          icon: LucideIcons.eye300,
                          color: AppColors.brand,
                          bold: true,
                          onTap: () => SetupGuideState.setHidden(false),
                        )
                      : _LinkButton(
                          key: const ValueKey('setup-hide'),
                          label: tl('أخفِ الكارت من الرئيسيّة'),
                          icon: LucideIcons.eyeOff300,
                          color: AppColors.textMid,
                          onTap: () {
                            final root = Navigator.of(context);
                            root.pop();
                            hideSetupCard(root.context);
                          },
                        ),
                ),
              ),
              Text(
                tl('ترجع لها من «الإعدادات» ثمّ «جهّز حسابك».'),
                textAlign: TextAlign.center,
                style: AppType.micro(color: AppColors.textLow),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.index, required this.step});
  final int index;
  final SetupStep step;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final info = kSetupSteps[step.id]!;
    final done = step.state == SetupStepState.done;
    final skipped = step.state == SetupStepState.skipped;
    final todo = step.state == SetupStepState.todo;
    return Container(
      key: ValueKey('setup-step-${step.id.name}'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: skipped ? AppColors.surfaceInput : AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: done ? AppColors.successSoftBorder : AppColors.border),
      )),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StepMark(index: index, state: step.state, info: info),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        info.title,
                        style: AppType.bodyBold(color: skipped ? AppColors.textMid : AppColors.textHi),
                      ),
                    ),
                    if (done) ...[
                      const SizedBox(width: Sp.sm),
                      ToneChip(label: tl('تمّت'), tone: AppTone.success, icon: LucideIcons.check300, dense: true),
                    ],
                    if (skipped) ...[
                      const SizedBox(width: Sp.sm),
                      ToneChip(label: tl('تخطّيتها'), tone: AppTone.neutral, dense: true),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                if (done && step.detail != null)
                  Text(step.detail!, style: AppType.muted(color: AppColors.success).copyWith(fontWeight: FontWeight.w700))
                else
                  Text(info.why, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
                if (todo) ...[
                  const SizedBox(height: Sp.sm),
                  Wrap(
                    spacing: Sp.sm,
                    runSpacing: Sp.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (step.id == SetupStepId.channel) ...[
                        _SmallButton(
                          key: const ValueKey('setup-channel-whatsapp'),
                          label: tl('واتساب'),
                          icon: ChannelIcons.whatsapp,
                          tone: AppTone.whatsapp,
                          onTap: () => openSetupStep(context, SetupStepId.channel),
                        ),
                        _SmallButton(
                          key: const ValueKey('setup-channel-telegram'),
                          label: tl('تلغرام'),
                          icon: ChannelIcons.telegram,
                          tone: AppTone.telegram,
                          onTap: () => openSetupStep(context, SetupStepId.channel, telegram: true),
                        ),
                      ] else
                        _SmallButton(
                          key: ValueKey('setup-go-${step.id.name}'),
                          label: info.action,
                          tone: AppTone.brand,
                          filled: true,
                          onTap: () => openSetupStep(context, step.id),
                        ),
                      _LinkButton(
                        key: ValueKey('setup-skip-${step.id.name}'),
                        label: tl('تخطّاها'),
                        color: AppColors.textMid,
                        onTap: () => _setSkip(context, step.id, true),
                      ),
                    ],
                  ),
                ],
                if (skipped) ...[
                  const SizedBox(height: Sp.xs),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _LinkButton(
                      key: ValueKey('setup-undo-${step.id.name}'),
                      label: tl('أعِدها'),
                      icon: LucideIcons.undo2300,
                      color: AppColors.brand,
                      bold: true,
                      onTap: () => _setSkip(context, step.id, false),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// علامة الخطوة: رقمها (الباقية) · صحٌّ أخضر (تمّت) · سهم التخطّي الرماديّ.
class _StepMark extends StatelessWidget {
  const _StepMark({required this.index, required this.state, required this.info});
  final int index;
  final SetupStepState state;
  final SetupStepInfo info;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (state == SetupStepState.todo) return _IconBox(icon: info.icon, tone: info.tone, size: 38);
    final done = state == SetupStepState.done;
    return Container(
      width: 38,
      height: 38,
      decoration: Look.decor(BoxDecoration(
        color: done ? AppColors.successSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: done ? AppColors.successSoftBorder : AppColors.border),
      )),
      child: Icon(done ? LucideIcons.check300 : LucideIcons.skipForward300, size: 18, color: done ? AppColors.success : AppColors.textLow),
    );
  }
}
