import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';

/// «جهّز حسابك» (٢٩ نوفمبر — المالك: «الوكلاء اغلبهم… مجاي يعرف الميزات الرئيسية… نسويلهم خطوات الاعدادات… يقودهم يكملون
/// الاشياء الاساسية»، ثمّ «يكدر يختطى الخطوة… ميريد يربط واتساب نضيفله تلي كرام»).
///
/// كارتٌ بأوّل الرئيسيّة: كم خطوةً تمّت من السبع، وشريط تقدّم، والخطوة الجاية بزرّها. «كلّ الخطوات» يفتح ورقةً بالسبع: كلّ خطوةٍ
/// تتعلّم «تمّت» وحدها من حال الحساب (لا علامةٌ يضعها الوكيل)، وكلّ خطوةٍ تُتخطّى وترجع. قناة الرسائل: واتساب **أو** تلغرام —
/// أيّهما يكفي. الكارت يختفي حين لا يبقى شيء (كلّها تمّت أو تُخطّيت) أو حين يخفيه الوكيل.
///
/// ⚠️ نموذجٌ للموافقة: الحال من [SetupGuideState.data] (يملؤها الاختبار وحده الآن) — بلا بيانات لا يظهر شيء.
enum SetupStepId { channel, autoMessages, prices, agentCode, devices, employees, expenses }

enum SetupStepState { todo, done, skipped }

@immutable
class SetupStep {
  const SetupStep(this.id, this.state, {this.detail});
  final SetupStepId id;
  final SetupStepState state;

  /// سطر ما تمّ: «تلغرام مربوط» · «12 جهاز».
  final String? detail;
}

@immutable
class SetupGuideData {
  const SetupGuideData(this.steps);
  final List<SetupStep> steps;

  int get total => steps.length;
  int get done => steps.where((s) => s.state == SetupStepState.done).length;
  int get skipped => steps.where((s) => s.state == SetupStepState.skipped).length;
  int get left => total - done - skipped;
  SetupStep? get next {
    for (final s in steps) {
      if (s.state == SetupStepState.todo) return s;
    }
    return null;
  }
}

/// حال «جهّز حسابك» للجلسة. null ⇒ لا كارت.
class SetupGuideState {
  SetupGuideState._();
  static final data = ValueNotifier<SetupGuideData?>(null);
  static final hidden = ValueNotifier<bool>(false);

  @visibleForTesting
  static void reset() {
    data.value = null;
    hidden.value = false;
  }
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

const Map<SetupStepId, SetupStepInfo> kSetupSteps = {
  SetupStepId.channel: SetupStepInfo(
    'قناة رسائل المشتركين',
    'حتى يوصل المشترك تنبيه الانتهاء والدين والوصل — واتساب أو تلغرام، وحدة تكفي',
    LucideIcons.messagesSquare,
    AppTone.success,
    'اربط',
  ),
  SetupStepId.autoMessages: SetupStepInfo(
    'الرسائل التلقائيّة',
    'تنبيه قرب الانتهاء وتذكير الدين يطلعن وحدهن كل يوم',
    LucideIcons.bellRing,
    AppTone.warning,
    'فعّلها',
  ),
  SetupStepId.prices: SetupStepInfo(
    'أسعار البيع للباقات',
    'حتى تطلع أرباحك صحيحة بالتقارير ويعرف موظّفك السعر',
    LucideIcons.tag,
    AppTone.brand,
    'حدّد الأسعار',
  ),
  SetupStepId.agentCode: SetupStepInfo(
    'رمز الوكيل لتطبيق المشترك',
    'مشتركينك يدخلون تطبيق MyServices ويشوفون اشتراكهم ويسدّدون ديونهم',
    LucideIcons.qrCode,
    AppTone.info,
    'اعرض الرمز',
  ),
  SetupStepId.devices: SetupStepInfo(
    'أجهزة الشبكة',
    'أضف المايكروتك والأبراج حتى يوصلك إشعار إذا انقطع جهاز',
    LucideIcons.router,
    AppTone.brand,
    'أضف جهاز',
  ),
  SetupStepId.employees: SetupStepInfo(
    'الموظّفين',
    'كل موظّف بحسابه وصلاحيّاته، وعمليّاته تنحسب عليه',
    LucideIcons.users,
    AppTone.info,
    'أضف موظّف',
  ),
  SetupStepId.expenses: SetupStepInfo(
    'المصاريف',
    'سجّل مصاريفك حتى يطلع صافي ربحك صحيح',
    LucideIcons.wallet,
    AppTone.danger,
    'سجّل مصروف',
  ),
};

/// «3 تمّت · تخطّيت 1 · باقي 3».
String setupProgressLine(SetupGuideData d) {
  final parts = <String>['${d.done} من ${d.total} تمّت'];
  if (d.skipped > 0) parts.add('تخطّيت ${d.skipped}');
  if (d.left > 0) parts.add(d.left == 1 ? 'باقي خطوة' : 'باقي ${d.left}');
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
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _IconBox(icon: LucideIcons.listChecks, tone: AppTone.brand, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('جهّز حسابك', style: AppType.cardTitleBold(color: AppColors.textHi)),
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
                      Text('الخطوة الجاية', style: AppType.micro(color: AppColors.textLow)),
                      Text(info.title, style: AppType.bodyBold(color: AppColors.textHi)),
                    ],
                  ),
                ),
                const SizedBox(width: Sp.sm),
                _SmallButton(label: 'ابدأ', tone: AppTone.brand, filled: true, onTap: () => showSetupGuideSheet(context)),
              ],
            ),
          ),
          const SizedBox(height: Sp.xs),
          Row(
            children: [
              _LinkButton(
                key: const ValueKey('setup-all'),
                label: 'كلّ الخطوات',
                icon: LucideIcons.list,
                color: AppColors.brand,
                bold: true,
                onTap: () => showSetupGuideSheet(context),
              ),
              const Spacer(),
              _LinkButton(key: const ValueKey('setup-skip-next'), label: 'تخطّاها', color: AppColors.textMid, onTap: () {}),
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
  const _SmallButton({required this.label, required this.tone, this.icon, this.filled = false, required this.onTap});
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
      color: filled ? (tone == AppTone.brand ? AppColors.brand : tone.fill) : tone.softBg,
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
  SetupGuideState.hidden.value = true;
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(
    SnackBar(
      key: const ValueKey('setup-hidden-snack'),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 6),
      content: Text('انخفى «جهّز حسابك» — ترجعه من «الإعدادات»', style: AppType.body(color: AppColors.onBrand)),
      action: SnackBarAction(label: 'تراجع', onPressed: () => SetupGuideState.hidden.value = false),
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
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.brandSoftBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const _IconBox(icon: LucideIcons.listChecks, tone: AppTone.brand, size: 34),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('جهّز حسابك', style: AppType.bodyBold(color: AppColors.textHi)),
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
                      label: 'كلّ الخطوات',
                      icon: LucideIcons.list,
                      color: AppColors.brand,
                      bold: true,
                      onTap: () => showSetupGuideSheet(context),
                    ),
                    const Spacer(),
                    Text('أظهره بالرئيسية', style: AppType.label(color: AppColors.textMid)),
                    const SizedBox(width: Sp.xs),
                    Switch(
                      key: const ValueKey('setup-show-home'),
                      value: !hidden,
                      onChanged: (v) => SetupGuideState.hidden.value = !v,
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
            icon: LucideIcons.listChecks,
            title: 'جهّز حسابك',
            subtitle: setupProgressLine(data),
            onClose: () => Navigator.of(context).pop(),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProgressBar(data: data),
              const SizedBox(height: Sp.sm),
              Text(
                'كل خطوة تتعلّم «تمّت» وحدها لمّا تسوّيها. اللي ما تحتاجها تخطّاها، وترجعها متى ما تريد.',
                style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
              ),
              const SizedBox(height: Sp.md),
              for (var i = 0; i < data.steps.length; i++) ...[
                _StepRow(index: i + 1, step: data.steps[i]),
                const SizedBox(height: Sp.sm),
              ],
              const SizedBox(height: Sp.xs),
              Center(
                child: _LinkButton(
                  key: const ValueKey('setup-hide'),
                  label: 'أخفِ الكارت من الرئيسيّة',
                  icon: LucideIcons.eyeOff,
                  color: AppColors.textMid,
                  onTap: () {
                    final root = Navigator.of(context);
                    root.pop();
                    hideSetupCard(root.context);
                  },
                ),
              ),
              Text(
                'ترجع لها من «الإعدادات» ثمّ «جهّز حسابك وشرح الأقسام».',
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
      decoration: BoxDecoration(
        color: skipped ? AppColors.surfaceInput : AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: done ? AppColors.successSoftBorder : AppColors.border),
      ),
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
                      const ToneChip(label: 'تمّت', tone: AppTone.success, icon: LucideIcons.check, dense: true),
                    ],
                    if (skipped) ...[
                      const SizedBox(width: Sp.sm),
                      const ToneChip(label: 'تخطّيتها', tone: AppTone.neutral, dense: true),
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
                        _SmallButton(label: 'واتساب', icon: LucideIcons.messageCircle, tone: AppTone.whatsapp, onTap: () {}),
                        _SmallButton(label: 'تلغرام', icon: LucideIcons.send, tone: AppTone.telegram, onTap: () {}),
                      ] else
                        _SmallButton(label: info.action, tone: AppTone.brand, filled: true, onTap: () {}),
                      _LinkButton(key: ValueKey('setup-skip-${step.id.name}'), label: 'تخطّاها', color: AppColors.textMid, onTap: () {}),
                    ],
                  ),
                ],
                if (skipped) ...[
                  const SizedBox(height: Sp.xs),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _LinkButton(
                      key: ValueKey('setup-undo-${step.id.name}'),
                      label: 'رجّعها',
                      icon: LucideIcons.undo2,
                      color: AppColors.brand,
                      bold: true,
                      onTap: () {},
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
      decoration: BoxDecoration(
        color: done ? AppColors.successSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: done ? AppColors.successSoftBorder : AppColors.border),
      ),
      child: Icon(done ? LucideIcons.check : LucideIcons.skipForward, size: 18, color: done ? AppColors.success : AppColors.textLow),
    );
  }
}
