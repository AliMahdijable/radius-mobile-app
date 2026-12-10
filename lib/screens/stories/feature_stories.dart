import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../api/balance_reports_api.dart';
import '../../api/debt_cutoff_api.dart';
import '../../api/feature_stories_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../app_modules.dart';
import '../my_alerts/notif_sounds_screen.dart';
import '../reports/balance_reports_screen.dart';
import '../reports/debt_cutoff_screen.dart';
import '../reports/v2/finance_report_v2_screen.dart';
import '../settings_screen.dart';
import '../setup/section_help.dart';
import '../shell_nav.dart';
import '../telegram/telegram_screen.dart';

part 'feature_story_viewer.dart';

/// «قصص الميزات» (٧ ديسمبر ٢٠٢٦). المالك: «نسوي هنت اعلان داخل التطبيق … جربت فلان ميزة … بيها رابط شرح»، ثمّ اختار شكل
/// «القصص» («الفكره كلش عجبتني مال قصص نمشي عليها») بشرط «لازم نخلي حريه يكدر يخفيهن».
///
/// دوائر بالرئيسيّة بعد الرصيد والمدينين (لحد ٥، الجديدة بحلقةٍ خضراء)، والنقرة قصّةٌ بملء الشاشة: صورة الميزة، جملة، «جرّبها»
/// (تفتح الشاشة) و«شوف الشرح» («شرح الأقسام» على سؤاله) — وتمشي وحدها للقصّة الجاية. الإخفاء: دائرة «إخفاء» آخر الصفّ،
/// أو «⋯» بالقصّة (هذي القصّة / كلّ القصص)، والإرجاع من «الإعدادات» › «قصص الميزات». المحتوى كلّه من لوحة المالك.

// ═══════════════════════════════ الحال ═══════════════════════════════

class FeatureStoriesState {
  FeatureStoriesState._();

  /// ما قاله الخادم لهذه الجلسة؛ null ⇒ لم يُسأل أو تعذّر (لا دوائر).
  static final reply = ValueNotifier<FeatureStoriesReply?>(null);

  static const ttl = Duration(minutes: 5);
  static int _epoch = 0;
  static DateTime? _at;
  static Future<void>? _inflight;

  /// من الخادم (مرّةً لكلّ خمس دقائق، وطلبٌ واحدٌ جارٍ). تعذّر ⇒ يبقى ما كان (لا وميض).
  static Future<void> load({bool fresh = false}) {
    final running = _inflight;
    if (running != null) return running;
    final at = _at;
    if (!fresh && at != null && DateTime.now().difference(at) < ttl) return Future.value();
    final epoch = _epoch;
    final f = () async {
      final r = await FeatureStoriesApi.fetch();
      if (epoch != _epoch || r == null) return;
      reply.value = r;
      _at = DateTime.now();
    }();
    final done = f.whenComplete(() => _inflight = null);
    _inflight = done;
    return done;
  }

  /// تبدّل الصفحة/الجلسة أو «كل الشركات»: لا قصص الصفحة السابقة ولو لحظة.
  static void clear() {
    _epoch += 1;
    _at = null;
    _inflight = null;
    reply.value = null;
  }

  @visibleForTesting
  static void debugSet(FeatureStoriesReply? r) {
    _epoch += 1;
    _inflight = null;
    _at = r == null ? null : DateTime.now();
    reply.value = r;
  }

  static List<FeatureStory> get visible {
    final r = reply.value;
    if (r == null || !r.enabled || r.hidden) return const [];
    return r.stories;
  }

  /// شاهدها: الحلقة رماديّة هنا (الترتيب يبقى حتى التحميل القادم) + حدثٌ للخادم مرّة.
  static void markSeen(int id) {
    final r = reply.value;
    if (r == null) return;
    final i = r.stories.indexWhere((s) => s.id == id);
    if (i < 0 || r.stories[i].seen) return;
    final list = [...r.stories];
    list[i] = list[i].copyWith(seen: true);
    reply.value = r.copyWith(stories: List.unmodifiable(list));
    unawaited(FeatureStoriesApi.event(id, 'seen'));
  }

  static void event(int id, String e) => unawaited(FeatureStoriesApi.event(id, e));

  /// إخفاءٌ/إرجاعٌ بالخادم: الواجهة تتغيّر فوراً، وإن تعذّر الطلب ترجع كما كانت (false).
  static Future<bool> _prefs(Map<String, Object> body, FeatureStoriesReply? optimistic) async {
    final before = reply.value;
    if (optimistic != null) reply.value = optimistic;
    final r = await FeatureStoriesApi.prefs(body);
    if (r == null) {
      reply.value = before;
      return false;
    }
    reply.value = r;
    _at = DateTime.now();
    return true;
  }

  static Future<bool> setHidden(bool hidden) {
    final r = reply.value;
    return _prefs({'hidden': hidden}, r?.copyWith(hidden: hidden));
  }

  static Future<bool> hideOne(int id) {
    final r = reply.value;
    return _prefs({'hide': id}, r?.copyWith(stories: List.unmodifiable(r.stories.where((s) => s.id != id)), hiddenCount: r.hiddenCount + 1));
  }

  static Future<bool> unhideOne(int id) => _prefs({'unhide': id}, null);

  /// «رجّع كلّ القصص»: المخفيّة بعينها + إخفاء الكلّ.
  static Future<bool> showAll() => _prefs({'unhideAll': true}, null);
}

// ═══════════════════════════════ الأيقونات والوجهات ═══════════════════════════════

const Map<String, IconData> kStoryIcons = {
  'sparkles': LucideIcons.sparkles300,
  'landmark': LucideIcons.landmark300,
  'calendar_clock': LucideIcons.calendarClock300,
  'user_x': LucideIcons.userX300,
  'bell_ring': LucideIcons.bellRing300,
  'wallet': LucideIcons.wallet300,
  'book_open': LucideIcons.bookOpen300,
  'chart_column': LucideIcons.chartColumn300,
  'users': LucideIcons.users300,
  'router': LucideIcons.router300,
  'message_circle': LucideIcons.messageCircle300,
  'receipt': LucideIcons.receipt300,
  'banknote': LucideIcons.banknote300,
  'settings': LucideIcons.settings300,
  'gift': LucideIcons.gift300,
  'zap': LucideIcons.zap300,
};

IconData storyIcon(String key) => kStoryIcons[key] ?? LucideIcons.sparkles300;

/// مفاتيح «جرّبها» التي يعرف التطبيق فتحها (الخادم TRY_TARGETS يطابقها). مفتاحٌ غيرها ⇒ لا زرّ.
const kStoryTargets = {
  'finance_report', 'settlements', 'balance_reports', 'reports', 'debt_cutoff', 'subscribers', 'devices', 'managers',
  'employees', 'packages', 'expenses', 'portal', 'notif_sounds', 'telegram', 'settings',
};

bool storyCanTry(FeatureStory s) => s.tryTarget != null && kStoryTargets.contains(s.tryTarget);

HelpSection? storyHelpSection(FeatureStory s) {
  final h = s.help;
  if (h == null) return null;
  for (final x in HelpSection.values) {
    if (x.name == h.section) return x;
  }
  return null;
}

/// للاختبار: يلتقط فتح الوجهة بدل التنقّل.
@visibleForTesting
void Function(String target)? debugStoryTargetSink;

/// يفتح شاشة «جرّبها» — بأقفال «قوائم أخرى» نفسها: بلا صلاحيّة ⇒ رسالة القفل لا شاشةٌ يرفضها الخادم.
Future<void> openStoryTarget(BuildContext context, String target) async {
  final sink = debugStoryTargetSink;
  if (sink != null) {
    sink(target);
    return;
  }
  final nav = Navigator.of(context);
  void push(Widget Function() page) => nav.push(MaterialPageRoute<void>(builder: (_) => page()));
  switch (target) {
    case 'subscribers':
      ShellNav.openTab(ShellNav.tabSubscribers);
      return;
    case 'devices':
      ShellNav.openTab(ShellNav.tabDevices);
      return;
    case 'finance_report':
      if (!Perms.has('reports.financial')) return showNoPermission(context);
      return push(() => const FinanceReportV2Screen());
    case 'balance_reports':
      final me = BalanceReportsState.last ?? await BalanceReportsState.refresh();
      if (!context.mounted) return;
      if (me == null || !me.featureEnabled) return showNoPermission(context, message: tl('«تقارير الأرصدة» غير مفتوحة لصفحتك'));
      if (me.isEmployee && !(me.canView ?? false)) return showNoPermission(context);
      return push(() => const BalanceReportsScreen());
    case 'debt_cutoff':
      final dc = DebtCutoffState.last ?? await DebtCutoffState.refresh();
      if (!context.mounted) return;
      if (dc == null || !dc.featureEnabled) return showNoPermission(context, message: tl('«إيقاف المدينين» غير مفتوح لصفحتك'));
      return push(() => const DebtCutoffScreen());
    case 'notif_sounds':
      return push(() => const NotifSoundsScreen());
    case 'telegram':
      return push(() => const TelegramScreen());
    case 'settings':
      return push(() => const SettingsScreen());
  }
  // أقسام «قوائم أخرى»: التقارير، التسوية، المدراء، الموظفون، الباقات، المصاريف، البوّابة
  AppModule? m;
  for (final x in buildAppModules()) {
    if (x.id == target) {
      m = x;
      break;
    }
  }
  if (m == null) return showNoPermission(context, message: tl('هذا القسم غير موجود في شركتك'));
  if (m.isLocked) return showNoPermission(context, message: m.unavailable);
  final page = m.page;
  return push(page);
}

// ═══════════════════════════════ صفّ الرئيسيّة ═══════════════════════════════

/// الدوائر بعد الرصيد والمدينين — لا شيء ولا مساحة بلا قصص (مطفأ، مخفيّ، تعذّر، أو لا قصّة الآن).
class FeatureStoriesRow extends StatelessWidget {
  const FeatureStoriesRow({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<FeatureStoriesReply?>(
      valueListenable: FeatureStoriesState.reply,
      builder: (context, _, __) {
        final list = FeatureStoriesState.visible;
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: Sp.md),
          child: SizedBox(
            key: const ValueKey('stories-row'),
            height: 112,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              children: [
                for (var i = 0; i < list.length; i++) ...[
                  if (i > 0) const SizedBox(width: Sp.sm),
                  _StoryBubble(key: ValueKey('story-bubble-${list[i].id}'), story: list[i], onTap: () => openFeatureStories(context, i)),
                ],
                const SizedBox(width: Sp.sm),
                _HideBubble(onTap: () => confirmHideAllStories(context)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StoryBubble extends StatelessWidget {
  const _StoryBubble({super.key, required this.story, required this.onTap});
  final FeatureStory story;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fresh = !story.seen;
    return Semantics(
      button: true,
      label: fresh ? tl('قصّة جديدة: {0}', [story.label]) : tl('قصّة: {0}', [story.label]),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 76,
          child: Column(
            children: [
              _Ring(
                fresh: fresh,
                child: Icon(storyIcon(story.icon), size: 26, color: fresh ? AppColors.brand : AppColors.textMid),
              ),
              const SizedBox(height: Sp.x6),
              Text(
                story.label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: (fresh ? AppType.microBold(color: AppColors.textHi) : AppType.micro(color: AppColors.textMid)).copyWith(height: 1.3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// الحلقة: خضراء = جديدة لم تُفتح، ورماديّة رفيعة = شاهدها.
class _Ring extends StatelessWidget {
  const _Ring({required this.fresh, required this.child});
  final bool fresh;
  final Widget child;
  static const size = 66.0;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: fresh ? AppColors.brand : AppColors.border, width: fresh ? 2.2 : 1),
      ),
      child: Container(
        decoration: BoxDecoration(shape: BoxShape.circle, color: fresh ? AppColors.brandSoftBg : AppColors.surfaceInput),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }
}

/// آخر الصفّ: «إخفاء» — حرّية الوكيل بنقرةٍ واحدة (يرجّعها من الإعدادات).
class _HideBubble extends StatelessWidget {
  const _HideBubble({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Semantics(
      button: true,
      label: tl('إخفاء القصص'),
      child: GestureDetector(
        key: const ValueKey('stories-hide'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 76,
          child: Column(
            children: [
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.border)),
                alignment: Alignment.center,
                child: Icon(LucideIcons.eyeOff300, size: 22, color: AppColors.textLow),
              ),
              const SizedBox(height: Sp.x6),
              Text(tl('إخفاء'), maxLines: 2, textAlign: TextAlign.center, style: AppType.micro(color: AppColors.textLow).copyWith(height: 1.3)),
            ],
          ),
        ),
      ),
    );
  }
}

void _snack(BuildContext context, String text, {VoidCallback? undo}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 6),
    content: Text(text, style: AppType.body(color: AppColors.onBrand)),
    action: undo == null ? null : SnackBarAction(label: tl('تراجع'), onPressed: undo),
  ));
}

/// «إخفاء» آخر الصفّ: سؤالٌ بسطر ثمّ إخفاء الكلّ — و«تراجع» لحظتها.
Future<void> confirmHideAllStories(BuildContext context) async {
  final ok = await showAppSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (c) => DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.eyeOff300,
        title: tl('تخفي القصص؟'),
        subtitle: tl('لا تظهر في الرئيسيّة بعد'),
        onClose: () => Navigator.of(c).pop(false),
      ),
      body: Text(
        tl('تعيدها متى شئت من «الإعدادات» › «قصص الميزات».'),
        key: const ValueKey('stories-hide-sheet'),
        style: AppType.body(color: AppColors.textMid),
      ),
      footer: SheetFooterBar(label: tl('إخفاء القصص'), icon: LucideIcons.eyeOff300, onPressed: () => Navigator.of(c).pop(true)),
    ),
  );
  if (ok != true || !context.mounted) return;
  await _hideAll(context);
}

Future<void> _hideAll(BuildContext context) async {
  final done = await FeatureStoriesState.setHidden(true);
  if (!context.mounted) return;
  if (!done) return _snack(context, tl('تعذّر الإخفاء — أعد المحاولة'));
  _snack(context, tl('أُخفيت القصص — تعيدها من «الإعدادات»'), undo: () => FeatureStoriesState.setHidden(false));
}

Future<void> _hideOne(BuildContext context, FeatureStory s) async {
  final done = await FeatureStoriesState.hideOne(s.id);
  if (!context.mounted) return;
  if (!done) return _snack(context, tl('تعذّر الإخفاء — أعد المحاولة'));
  _snack(context, tl('أُخفيت قصّة «{0}»', [s.label]), undo: () => FeatureStoriesState.unhideOne(s.id));
}

// ═══════════════════════════════ الإعدادات ═══════════════════════════════

/// «الإعدادات» › «قصص الميزات»: تظهر في الرئيسيّة أو لا، وإرجاع ما أخفاه بعينه.
Future<void> showStoriesSettingsSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (c) => const _StoriesSettingsSheet(),
  );
}

class _StoriesSettingsSheet extends StatefulWidget {
  const _StoriesSettingsSheet();

  @override
  State<_StoriesSettingsSheet> createState() => _StoriesSettingsSheetState();
}

class _StoriesSettingsSheetState extends State<_StoriesSettingsSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<bool> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await f();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = ok ? null : tl('تعذّر الحفظ — أعد المحاولة');
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<FeatureStoriesReply?>(
      valueListenable: FeatureStoriesState.reply,
      builder: (context, r, _) {
        final hidden = r?.hidden ?? false;
        final n = r?.hiddenCount ?? 0;
        return DesignSheet(
          header: SheetHeaderBar(
            icon: LucideIcons.lightbulb300,
            title: tl('قصص الميزات'),
            subtitle: tl('تعرّفك بالجديد في التطبيق وتنقلك إليه'),
            onClose: () => Navigator.of(context).pop(),
          ),
          body: Column(
            key: const ValueKey('stories-settings'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetSwitchRow(
                key: const ValueKey('stories-settings-switch'),
                label: tl('تظهر في الرئيسيّة'),
                icon: LucideIcons.lightbulb300,
                value: !hidden,
                enabled: !_busy,
                footnote: tl('دوائر صغيرة بعد الرصيد — حتى 5 قصص، والجديدة بحلقةٍ خضراء.'),
                onChanged: (v) => _run(() => FeatureStoriesState.setHidden(!v)),
              ),
              if (n > 0) ...[
                const SizedBox(height: Sp.md),
                OutlinedButton.icon(
                  key: const ValueKey('stories-settings-unhide'),
                  onPressed: _busy ? null : () => _run(FeatureStoriesState.showAll),
                  icon: const Icon(LucideIcons.eye300, size: 18),
                  label: Text(n == 1 ? tl('أعِد القصّة التي أخفيتها') : tl('أعِد القصص التي أخفيتها ({0})', [n])),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(H.button),
                    foregroundColor: AppColors.brand,
                    side: BorderSide(color: AppColors.brandSoftBorder),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: Sp.md),
                Text(_error!, style: AppType.label(color: AppColors.error)),
              ],
            ],
          ),
        );
      },
    );
  }
}
