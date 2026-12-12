import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الرسائل المجدولة» — التصميم الجديد (مقترح ١٢ ديسمبر ٢٠٢٦؛ المالك: «اعداه تصميم جدوله الاشعارات واضافة هنت لجدوله تلقائي …
/// بحيث يكدر يوكف او يلغي الجدوله بشي احترافي»).
///   • هنتٌ بالرئيسيّة بعد الرصيد والمدينين: لكلّ جدولةٍ تعمل سطرٌ واحد — متى تخرج أوّل رسالة ولكم مشترك.
///   • ورقة إدارة لكلّ جدولة: الحالة، والقادم بعدده (ولـ«قرب الانتهاء» الأسبوع القادم يوماً يوماً)، وآخر تنفيذٍ بنتيجته، والرسالة كما
///     تصل، ثمّ «ألغِ هذه المرّة» و«أوقف مؤقّتاً» و«تعديل» و«إيقاف» آخراً.
///   • كروت الشاشة: القاعدة بالكلام وشارة الحالة والقادم وآخر تنفيذ — الضبط نفسه بورقة «تعديل» بحفظٍ واحد.
/// البيانات من ملخّص الخادم (يُبنى بعد موافقة المالك على التصميم) — هنا النموذج والواجهة.

enum SchedKind { expiry, debt }

enum SchedState { on, paused, skipNext, off }

/// تنفيذٌ قادم: وقته (بتوقيت بغداد) وكم مشتركاً يطابقه الآن.
class SchedDay {
  const SchedDay(this.at, this.count);
  final DateTime at;
  final int count;
}

/// آخر تنفيذ: وقته وما أُرسل وما فشل.
class SchedLast {
  const SchedLast({required this.at, required this.sent, this.failed = 0});
  final DateTime at;
  final int sent;
  final int failed;
}

class SchedSummary {
  const SchedSummary({
    required this.kind,
    required this.state,
    required this.hour,
    required this.minute,
    this.daysBefore,
    this.weekDays = const [0, 1, 2, 3, 4, 5, 6],
    this.monthDays = const [],
    this.upcoming = const [],
    this.last,
    this.weekSent,
    this.weekFailed = 0,
    this.debtors,
    this.noPhone,
    this.debtTotal,
    this.pausedUntil,
    this.message,
  });

  final SchedKind kind;
  final SchedState state;
  final int hour;
  final int minute;

  /// «قرب الانتهاء»: قبل الانتهاء بكم يوم.
  final int? daysBefore;

  /// 0 = الأحد … 6 = السبت (ترتيب الخادم).
  final List<int> weekDays;

  /// غير فارغة ⇒ شهريّة بهذه الأيّام.
  final List<int> monthDays;

  /// التنفيذات القادمة بأعدادها (أوّلها القادم) — «قرب الانتهاء» سبعة أيّام، و«تذكير الدين» تنفيذه القادم.
  final List<SchedDay> upcoming;
  final SchedLast? last;

  /// آخر سبعة أيّام (للجدولة اليوميّة).
  final int? weekSent;
  final int weekFailed;

  /// «تذكير الدين»: المدينون كلّهم، ومن لا رقم له منهم، ومجموع ديونهم.
  final int? debtors;
  final int? noPhone;
  final num? debtTotal;
  final DateTime? pausedUntil;

  /// نصّ الرسالة كما تصل مشتركاً (مثال).
  final String? message;

  bool get monthly => monthDays.isNotEmpty;
  SchedDay? get next => upcoming.isEmpty ? null : upcoming.first;

  /// أوّل تنفيذٍ قادم يخرج فيه شيء.
  SchedDay? get firstSend {
    for (final d in upcoming) {
      if (d.count > 0) return d;
    }
    return null;
  }
}

/// ما يعرضه هنت الرئيسيّة (يملؤه ملخّص الخادم) — null أو فارغة ⇒ لا شيء ولا مساحة.
class SchedHintState {
  static final data = ValueNotifier<List<SchedSummary>?>(null);

  /// الساعة (بتوقيت الهاتف = بغداد) — تُحقن في اللقطات.
  static DateTime Function() clock = DateTime.now;
  static void reset() {
    data.value = null;
    clock = DateTime.now;
  }
}

/* ───────────────────────── النصوص ───────────────────────── */

const _dayNames = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _dayShort = ['أحد', 'إثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت'];

String _dayName(DateTime d) => tl(_dayNames[d.weekday % 7]);

/// «9:00 صباحاً» · «4:00 مساءً» · «12:00 ظهراً» · «12:00 منتصف الليل»
String schedClock(int h, int m) {
  if (h == 0 && m == 0) return _nb(tl('12:00 منتصف الليل'));
  if (h == 12 && m == 0) return _nb(tl('12:00 ظهراً'));
  final h12 = h % 12 == 0 ? 12 : h % 12;
  final hm = '$h12:${m.toString().padLeft(2, '0')}';
  return _nb(h < 12 ? tl('{0} صباحاً', [hm]) : tl('{0} مساءً', [hm]));
}

String _date(DateTime d) => '${d.year}/${d.month}/${d.day}';

int _daysFrom(DateTime now, DateTime at) =>
    DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;

/// «اليوم 4:00 مساءً» · «غداً 9:00 صباحاً» · «الثلاثاء 9:00 صباحاً» (خلال الأسبوع) · «2026/11/15، 9:00 صباحاً»
String schedWhen(DateTime at, DateTime now) {
  final diff = _daysFrom(now, at);
  final c = schedClock(at.hour, at.minute);
  if (diff == 0) return tl('اليوم {0}', [c]);
  if (diff == 1) return tl('غداً {0}', [c]);
  if (diff == -1) return tl('أمس {0}', [c]);
  if (diff > 1 && diff < 7) return '${_dayName(at)} $c';
  return '${_date(at)}، $c';
}

/// «غداً» · «الثلاثاء» · «2026/12/22» — اليوم وحده.
String schedDay(DateTime at, DateTime now) {
  final diff = _daysFrom(now, at);
  if (diff == 0) return tl('اليوم');
  if (diff == 1) return tl('غداً');
  if (diff > 1 && diff < 7) return _dayName(at);
  return _date(at);
}

/// «لمشتركٍ واحد» · «لمشتركَين» · «لـ5 مشتركين» · «لـ53 مشتركاً»
String schedForSubs(int n) {
  if (n == 1) return _nb(tl('لمشتركٍ واحد'));
  if (n == 2) return tl('لمشتركَين');
  return tl('لـ{0}', [_nb(arCount(n, one: tl('مشترك'), two: '', few: tl('مشتركين'), many: tl('مشتركاً')))]);
}

/// مسافةٌ لا يُكسر عندها السطر: «53 مشتركاً» و«9:00 صباحاً» تبقى كلٌّ منها على سطرٍ واحد.
String _nb(String s) => s.replaceAll(' ', '\u00A0');

/// «رسالة» · «رسالتان» · «5 رسائل» · «49 رسالة»
String schedMessages(int n) => _nb(arCount(n, one: tl('رسالة'), two: tl('رسالتان'), few: tl('رسائل'), many: tl('رسالة')));

String schedTitle(SchedKind k) => k == SchedKind.debt ? tl('تذكير الدين') : tl('قرب انتهاء الاشتراك');
IconData schedIcon(SchedKind k) => k == SchedKind.debt ? LucideIcons.bellRing300 : LucideIcons.alarmClock300;

/// لون الجدولة — كهرمانيّ كتذكيرات «حالة الرسائل» و«المدينون»/«قاربوا الانتهاء» بالرئيسيّة.
Color schedColor(SchedKind k) => AppColors.warning;

String _listAr(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join('، ')} و${names.last}';
}

/// القاعدة بالكلام: «كلّ يوم 4:00 مساءً» · «يوم 15 من كلّ شهر، 9:00 صباحاً» · «الأحد والخميس 6:00 مساءً»
String schedRule(SchedSummary s) {
  final c = schedClock(s.hour, s.minute);
  if (s.monthly) return tl('يوم {0} من كلّ شهر، {1}', [_listAr([for (final d in s.monthDays) '$d']), c]);
  if (s.weekDays.length >= 7) return tl('كلّ يوم {0}', [c]);
  return '${_listAr([for (final d in [...s.weekDays]..sort()) tl(_dayNames[d % 7])])} $c';
}

/// لمن تصل: «لمن ينتهي اشتراكه بعد 3 أيام» · «لكلّ من عليه دين»
String schedWho(SchedSummary s) =>
    s.kind == SchedKind.debt ? tl('لكلّ من عليه دين') : tl('لمن ينتهي اشتراكه بعد {0}', [arDays(s.daysBefore ?? 3)]);

/// شارة الحالة: النصّ ولونه — اللون للحالة وحدها.
(String, Color) schedStateLook(SchedSummary s, DateTime now) => switch (s.state) {
      SchedState.on => (tl('يعمل'), AppColors.success),
      SchedState.paused => (tl('موقوف حتى {0}', [schedWhen(s.pausedUntil ?? now, now)]), AppColors.warning),
      SchedState.skipNext => (tl('ملغى هذه المرّة'), AppColors.warning),
      SchedState.off => (tl('مطفأ'), AppColors.textLow),
    };

/// سطر الهنت: متى تخرج أوّل رسالة ولكم مشترك.
String schedHintLine(SchedSummary s, DateTime now) {
  switch (s.state) {
    case SchedState.paused:
      return tl('موقوف حتى {0}', [schedWhen(s.pausedUntil ?? now, now)]);
    case SchedState.off:
      return tl('مطفأ');
    case SchedState.on:
    case SchedState.skipNext:
      break;
  }
  final f = s.firstSend;
  if (f == null) return tl('لا أحد يطابقه خلال الأسبوع القادم');
  final line = '${schedWhen(f.at, now)} · ${schedForSubs(f.count)}';
  return s.state == SchedState.skipNext ? tl('ملغى هذه المرّة — بعده {0}', [line]) : line;
}

/* ───────────────────────── قطع مشتركة ───────────────────────── */

class _Dot extends StatelessWidget {
  const _Dot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

/// شارة الحالة: نقطةٌ ونصّ بلون الحالة على خلفيّةٍ خفيفة منه.
class SchedStatePill extends StatelessWidget {
  const SchedStatePill({super.key, required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm + 2, vertical: Sp.xs),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(R.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dot(color),
          const SizedBox(width: Sp.x6),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: color)),
          ),
        ],
      ),
    );
  }
}

/// كتلةٌ بعنوانٍ صغير فوقها.
class _Block extends StatelessWidget {
  const _Block({required this.title, required this.child, this.keyName});
  final String title;
  final Widget child;
  final String? keyName;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: keyName == null ? null : ValueKey(keyName),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Sp.x6, right: Sp.xxs, left: Sp.xxs),
          child: Text(title, style: AppType.labelBold(color: AppColors.textMid)),
        ),
        Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: child,
        ),
      ],
    );
  }
}

/* ───────────────────────── ١) حبّة الرئيسيّة + ورقتها ───────────────────────── */

/// حبّةٌ صغيرة بجانب «واتساب متصل» بالرئيسيّة: رمز الجدولة وعدد ما يعمل — الضغطة تفتح ورقة الرسائل المجدولة من الأسفل.
class ScheduledChip extends StatelessWidget {
  const ScheduledChip({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<List<SchedSummary>?>(
      valueListenable: SchedHintState.data,
      builder: (context, list, _) {
        final shown = [for (final s in list ?? const <SchedSummary>[]) if (s.state != SchedState.off) s];
        if (shown.isEmpty) return const SizedBox.shrink();
        final paused = shown.any((s) => s.state == SchedState.paused || s.state == SchedState.skipNext);
        return Padding(
          padding: const EdgeInsetsDirectional.only(end: 6),
          child: GestureDetector(
            key: const ValueKey('sched-chip'),
            behavior: HitTestBehavior.opaque,
            onTap: () => showScheduledListSheet(context),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.pill),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.calendarClock300, size: 13, color: paused ? AppColors.warning : AppColors.textMid),
                  const SizedBox(width: 5),
                  Text('${shown.length}', style: AppType.microBold(color: AppColors.textHi)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// ورقة «الرسائل المجدولة»: سطرٌ لكلّ جدولةٍ تعمل (متى تخرج أوّل رسالة ولكم مشترك) — السطر يفتح ورقة إدارتها.
Future<void> showScheduledListSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (ctx) {
      final now = SchedHintState.clock();
      final list = [for (final s in SchedHintState.data.value ?? const <SchedSummary>[]) if (s.state != SchedState.off) s];
      return DesignSheet(
        key: const ValueKey('sched-list-sheet'),
        header: SheetHeaderBar(
          icon: LucideIcons.calendarClock300,
          title: tl('الرسائل المجدولة'),
          subtitle: tl('تصل مشتركيك وحدها في أوقاتها'),
          tint: AppColors.textMid,
          tintBg: AppColors.surfaceInput,
          onClose: () => Navigator.of(ctx).maybePop(),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < list.length; i++) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
                    _HintRow(s: list[i], now: now),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Sp.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('sched-list-all'),
                onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => SchedulesV2Screen(items: list))),
                icon: Icon(LucideIcons.calendarClock300, size: 16, color: AppColors.brand),
                label: Text(tl('كلّ الجدولات وإعداداتها'), style: AppType.labelBold(color: AppColors.brand)),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _HintRow extends StatelessWidget {
  const _HintRow({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final (_, tone) = schedStateLook(s, now);
    return InkWell(
      key: ValueKey('sched-hint-${s.kind.name}'),
      onTap: () => showSchedManageSheet(context, s),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm + 2),
        child: Row(
          children: [
            _Dot(tone),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedTitle(s.kind),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(schedHintLine(s, now),
                      key: ValueKey('sched-hint-line-${s.kind.name}'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: Sp.sm),
            Icon(LucideIcons.chevronLeft300, size: 18, color: AppColors.textLow),
          ],
        ),
      ),
    );
  }
}

/* ───────────────────────── ٢) ورقة الإدارة ───────────────────────── */

Future<void> showSchedManageSheet(BuildContext context, SchedSummary s) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SchedManageSheet(s: s, now: SchedHintState.clock()),
  );
}

class SchedManageSheet extends StatelessWidget {
  const SchedManageSheet({super.key, required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final (label, tone) = schedStateLook(s, now);
    return DesignSheet(
      key: const ValueKey('sched-manage'),
      header: SheetHeaderBar(
        icon: schedIcon(s.kind),
        title: schedTitle(s.kind),
        subtitle: '${schedRule(s)} · ${schedWho(s)}',
        subtitleMaxLines: 3,
        tint: schedColor(s.kind),
        tintBg: schedColor(s.kind).withValues(alpha: 0.12),
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: AlignmentDirectional.centerStart, child: SchedStatePill(label: label, color: tone)),
          const SizedBox(height: Sp.md),
          _Block(
            title: tl('القادم'),
            keyName: 'sched-next',
            child: s.kind == SchedKind.debt ? _DebtNext(s: s, now: now) : _ExpiryWeek(s: s, now: now),
          ),
          if (s.last != null) ...[
            const SizedBox(height: Sp.md),
            _Block(title: tl('آخر تنفيذ'), keyName: 'sched-last', child: _LastRun(s: s, now: now)),
          ],
          if (s.message != null) ...[
            const SizedBox(height: Sp.md),
            _Block(title: tl('الرسالة كما تصل (مثال)'), keyName: 'sched-message', child: _Message(text: s.message!)),
          ],
          const SizedBox(height: Sp.lg),
          _Actions(s: s, now: now),
        ],
      ),
    );
  }
}

/// «تذكير الدين»: موعده القادم وعدده كبيراً، ثمّ من هم.
class _DebtNext extends StatelessWidget {
  const _DebtNext({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final n = s.next;
    if (n == null) return Text(tl('لا تنفيذ قادم'), style: AppType.muted(color: AppColors.textMid));
    final noPhone = s.noPhone ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedWhen(n.at, now), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(_date(n.at), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
                ],
              ),
            ),
            const SizedBox(width: Sp.md),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${n.count}', style: AppType.statValue(color: AppColors.textHi)),
                Text(tl('مشتركاً'), style: AppType.micro(color: AppColors.textMid)),
              ],
            ),
          ],
        ),
        if (s.debtors != null) ...[
          const SizedBox(height: Sp.sm),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: Sp.sm),
          Text(
            noPhone > 0
                ? tl('عليهم دين {0}، و{1} منهم بلا رقم هاتف', [arCount(s.debtors!, one: tl('مشترك'), two: tl('مشتركان'), few: tl('مشتركين'), many: tl('مشتركاً')), '$noPhone'])
                : tl('عليهم دين {0}', [arCount(s.debtors!, one: tl('مشترك'), two: tl('مشتركان'), few: tl('مشتركين'), many: tl('مشتركاً'))]),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45),
          ),
          if (s.debtTotal != null)
            Text(tl('مجموع ديونهم {0}', [withCurrency(formatIQD(s.debtTotal!))]),
                style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
        ],
        const SizedBox(height: Sp.xs),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('sched-who'),
            onPressed: () {},
            icon: Icon(LucideIcons.users300, size: 16, color: AppColors.brand),
            label: Text(tl('عرض المشتركين'), style: AppType.labelBold(color: AppColors.brand)),
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: Sp.xs), minimumSize: const Size(0, 36)),
          ),
        ),
      ],
    );
  }
}

/// «قرب الانتهاء»: الأسبوع القادم يوماً يوماً — كم يطابقه كلّ تنفيذ، وأوّل يومٍ تخرج فيه رسالة مميَّز.
class _ExpiryWeek extends StatelessWidget {
  const _ExpiryWeek({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final first = s.firstSend;
    final days = s.upcoming.take(7).toList();
    final empty = [for (final d in days) if (d.count == 0 && (first == null || d.at.isBefore(first.at))) d];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          first == null ? tl('لا أحد ينتهي اشتراكه خلال الأسبوع القادم') : tl('أوّل رسالة {0} · {1}', [schedWhen(first.at, now), schedForSubs(first.count)]),
          style: AppType.bodyBold(color: AppColors.textHi).copyWith(height: 1.45),
        ),
        if (empty.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            tl('{0}: لا أحد ينتهي اشتراكه بعد {1}', [_listAr([for (final d in empty) schedDay(d.at, now)]), arDays(s.daysBefore ?? 3)]),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45),
          ),
        ],
        const SizedBox(height: Sp.md),
        Row(
          key: const ValueKey('sched-week'),
          children: [
            for (var i = 0; i < days.length; i++) ...[
              if (i > 0) const SizedBox(width: Sp.xs),
              Expanded(child: _DayCell(day: days[i], now: now, first: first != null && days[i].at == first.at)),
            ],
          ],
        ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day, required this.now, required this.first});
  final SchedDay day;
  final DateTime now;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final diff = _daysFrom(now, day.at);
    final name = diff == 1 ? tl('غداً') : tl(_dayShort[day.at.weekday % 7]);
    final has = day.count > 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      decoration: BoxDecoration(
        color: first ? AppColors.brand.withValues(alpha: 0.10) : AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.sm),
        border: first ? Border.all(color: AppColors.brand.withValues(alpha: 0.45)) : null,
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(name, maxLines: 1, style: AppType.micro(color: AppColors.textMid)),
          ),
          const SizedBox(height: 2),
          Text('${day.count}',
              style: (has ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textLow))
                  .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }
}

class _LastRun extends StatelessWidget {
  const _LastRun({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l = s.last!;
    final ok = l.failed == 0;
    final result = l.sent == 0 && l.failed == 0
        ? tl('لم يطابقه أحد')
        : (ok
            ? tl('أُرسلت {0}، ولم تفشل أيّ رسالة', [schedMessages(l.sent)])
            : tl('أُرسلت {0}، وفشلت {1}', [schedMessages(l.sent), '${l.failed}']));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(ok ? LucideIcons.circleCheck300 : LucideIcons.circleAlert300, size: 18, color: ok ? AppColors.success : AppColors.warning),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedWhen(l.at, now), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(result, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4)),
                ],
              ),
            ),
          ],
        ),
        if (s.weekSent != null) ...[
          const SizedBox(height: Sp.sm),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: Sp.sm),
          Text(
            s.weekFailed == 0
                ? tl('آخر 7 أيام: {0}، بلا فشل', [schedMessages(s.weekSent!)])
                : tl('آخر 7 أيام: {0}، وفشلت {1}', [schedMessages(s.weekSent!), '${s.weekFailed}']),
            style: AppType.muted(color: AppColors.textMid),
          ),
        ],
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.md)),
      child: Text(text, maxLines: 24, overflow: TextOverflow.fade, style: AppType.body(color: AppColors.textBody).copyWith(height: 1.55)),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  String _skipNote() {
    final f = s.firstSend;
    if (f == null) return tl('لا تنفيذ قادم يخرج فيه شيء');
    if (s.kind == SchedKind.debt) {
      return tl('لا يصل تذكير {0} {1}، ويعود في موعده بعده', [schedDay(f.at, now), schedForSubs(f.count)]);
    }
    return tl('لا يصل تنبيه {0} {1}، ويعود من اليوم التالي', [schedDay(f.at, now), schedForSubs(f.count)]);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('sched-actions'),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          _ActionRow(keyName: 'sched-skip', icon: LucideIcons.skipForward300, title: tl('ألغِ هذه المرّة'), note: _skipNote(), onTap: () {}),
          Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
          _ActionRow(
            keyName: 'sched-pause',
            icon: LucideIcons.pause300,
            title: tl('أوقف مؤقّتاً'),
            note: tl('يوماً، أو 3 أيام، أو أسبوعاً، أو حتى تعيده'),
            onTap: () => showSchedPauseSheet(context, s),
          ),
          Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
          _ActionRow(keyName: 'sched-edit', icon: LucideIcons.pencil300, title: tl('تعديل الوقت والأيّام والرسالة'), onTap: () {}),
          Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
          _ActionRow(keyName: 'sched-stop', icon: LucideIcons.power300, title: tl('إيقاف {0}', [schedTitle(s.kind)]), danger: true, onTap: () {}),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.keyName, required this.icon, required this.title, this.note, this.danger = false, required this.onTap});
  final String keyName;
  final IconData icon;
  final String title;
  final String? note;
  final bool danger;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = danger ? AppColors.error : AppColors.textHi;
    return InkWell(
      key: ValueKey(keyName),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 20, color: danger ? AppColors.error : AppColors.textMid),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppType.bodyBold(color: c)),
                  if (note != null) ...[
                    const SizedBox(height: 2),
                    Text(note!, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4)),
                  ],
                ],
              ),
            ),
            if (!danger) ...[
              const SizedBox(width: Sp.sm),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.chevronLeft300, size: 18, color: AppColors.textLow),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/* ───────────────────────── ٣) «أوقف مؤقّتاً» ───────────────────────── */

Future<void> showSchedPauseSheet(BuildContext context, SchedSummary s) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SchedPauseSheet(s: s, now: SchedHintState.clock()),
  );
}

class SchedPauseSheet extends StatefulWidget {
  const SchedPauseSheet({super.key, required this.s, required this.now, this.initial = 1});
  final SchedSummary s;
  final DateTime now;

  /// الخيار المختار أوّلاً (للّقطات).
  final int initial;

  @override
  State<SchedPauseSheet> createState() => _SchedPauseSheetState();
}

class _SchedPauseSheetState extends State<SchedPauseSheet> {
  late int _pick = widget.initial;

  /// ما يفوته الإيقاف حتى [until] (null = حتى يعيده): كم تنفيذاً يخرج فيه شيء ولكم مشترك.
  String _misses(DateTime? until) {
    final hit = [for (final d in widget.s.upcoming) if (d.count > 0 && (until == null || d.at.isBefore(until))) d];
    if (until == null) return tl('لا يُرسل شيء حتى تعيده');
    if (hit.isEmpty) return tl('لا يفوّت شيئاً');
    final n = hit.fold<int>(0, (a, d) => a + d.count);
    if (hit.length == 1) return tl('يفوّت {0} {1}', [schedDay(hit.first.at, widget.now), schedForSubs(n)]);
    return tl('يفوّت {0} {1}', [arTimes(hit.length), schedForSubs(n)]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final now = widget.now;
    final options = <(String, DateTime?)>[
      (tl('يوماً واحداً'), now.add(const Duration(days: 1))),
      (tl('3 أيام'), now.add(const Duration(days: 3))),
      (tl('أسبوعاً'), now.add(const Duration(days: 7))),
      (tl('حتى أعيده'), null),
    ];
    return DesignSheet(
      key: const ValueKey('sched-pause-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.pause300,
        title: tl('أوقف مؤقّتاً'),
        subtitle: schedTitle(widget.s.kind),
        tint: AppColors.textMid,
        tintBg: AppColors.surfaceInput,
        onClose: () => Navigator.of(context).maybePop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('sched-pause-go'),
        label: tl('أوقف'),
        icon: LucideIcons.pause300,
        busy: false,
        enabled: true,
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tl('يعود للعمل وحده بعد المدّة، وما يفوته لا يُرسل لاحقاً.'),
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
          const SizedBox(height: Sp.md),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < options.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
                  InkWell(
                    key: ValueKey('sched-pause-$i'),
                    onTap: () => setState(() => _pick = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(_pick == i ? Icons.radio_button_checked : Icons.radio_button_off,
                                size: 20, color: _pick == i ? AppColors.brand : AppColors.textLow),
                          ),
                          const SizedBox(width: Sp.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(options[i].$1, style: AppType.bodyBold(color: AppColors.textHi)),
                                const SizedBox(height: 2),
                                Text(
                                  options[i].$2 == null
                                      ? _misses(null)
                                      : tl('يعود {0} · {1}', [schedWhen(options[i].$2!, now), _misses(options[i].$2)]),
                                  style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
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

/* ───────────────────────── ٤) الشاشة ───────────────────────── */

class SchedulesV2Screen extends StatelessWidget {
  const SchedulesV2Screen({super.key, required this.items});
  final List<SchedSummary> items;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final now = SchedHintState.clock();
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(tl('الرسائل المجدولة'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
          children: [
            Text(
              tl('رسائل تصل مشتركيك وحدها في أوقاتها. اضغط أيّاً منها لترى القادم، وتلغيه أو توقفه.'),
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
            ),
            const SizedBox(height: Sp.md),
            for (final s in items) ...[
              SchedCard(s: s, now: now),
              const SizedBox(height: Sp.md),
            ],
          ],
        ),
      ),
    );
  }
}

/// كرت جدولة: الاسم وشارة الحالة، القاعدة بالكلام، ثمّ القادم وآخر مرّة — الضغطة تفتح ورقة الإدارة.
class SchedCard extends StatelessWidget {
  const SchedCard({super.key, required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = schedStateLook(s, now);
    final f = s.firstSend;
    final l = s.last;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('sched-card-${s.kind.name}'),
        borderRadius: BorderRadius.circular(R.lg),
        onTap: () => showSchedManageSheet(context, s),
        child: Ink(
          padding: const EdgeInsets.all(Sp.lg),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          )),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: schedColor(s.kind).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(R.sm)),
                    child: Icon(schedIcon(s.kind), size: 16, color: schedColor(s.kind)),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(schedTitle(s.kind),
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.cardTitleBold(color: AppColors.textHi)),
                  ),
                  const SizedBox(width: Sp.sm),
                  Flexible(child: SchedStatePill(label: label, color: tone)),
                ],
              ),
              const SizedBox(height: Sp.x6),
              Text('${schedRule(s)} · ${schedWho(s)}', style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              const SizedBox(height: Sp.md),
              Divider(height: 1, thickness: 1, color: AppColors.divider),
              const SizedBox(height: Sp.md),
              _Fact(
                label: tl('القادم'),
                value: f == null ? tl('لا أحد يطابقه خلال الأسبوع القادم') : '${schedWhen(f.at, now)} · ${schedForSubs(f.count)}',
              ),
              if (l != null) ...[
                const SizedBox(height: Sp.sm),
                _Fact(
                  label: tl('آخر مرّة'),
                  value: l.sent == 0 && l.failed == 0
                      ? '${schedWhen(l.at, now)} · ${tl('لم يطابقه أحد')}'
                      : '${schedWhen(l.at, now)} · ${l.failed == 0 ? tl('أُرسلت {0}', [schedMessages(l.sent)]) : tl('أُرسلت {0}، وفشلت {1}', [schedMessages(l.sent), '${l.failed}'])}',
                ),
              ],
              const SizedBox(height: Sp.md),
              Row(
                children: [
                  Text(tl('إدارة'), style: AppType.labelBold(color: AppColors.brand)),
                  const SizedBox(width: Sp.xxs),
                  Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.brand),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 74,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textLow)),
        ),
        Expanded(child: Text(value, style: AppType.body(color: AppColors.textHi).copyWith(height: 1.45))),
      ],
    );
  }
}
