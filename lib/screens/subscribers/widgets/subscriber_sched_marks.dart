import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../services/subscriber_marks.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// علامات المشترك بجانب اسمه (١٧ ديسمبر ٢٠٢٦ — المالك: «اضافة علامة امام المشتركين … رمز تمثل هلشي … مع امكانيه النقر ع العلامه وشرح
/// شنو تخص»): أيقوناتٌ رفيعة بمقاس شارات الاسم (14) وبأيقونات أقسامها نفسها في «الأقسام»، ونقرتها تفتح ورقةً تشرح كلّ علامةٍ على هذا
/// المشترك وموعدها، وزرّاً لصفحته (هناك تُدار كلّها). الألوان هادئة: الإيقاف كهرمانيّ/أحمر، والتلقائيّ أخضر.
abstract final class SubMarkStyle {
  static IconData icon(SubMarkKind k) => switch (k) {
        SubMarkKind.disableSchedule => LucideIcons.calendarOff300,
        SubMarkKind.dcManual => LucideIcons.timer300,
        SubMarkKind.dueRemind => LucideIcons.bellRing300,
        SubMarkKind.debtAuto => LucideIcons.alarmClock300,
        SubMarkKind.autoActivate => LucideIcons.calendarClock300,
        SubMarkKind.autoExtend => LucideIcons.repeat300,
      };

  static AppTone tone(SubMarkKind k) => switch (k) {
        SubMarkKind.disableSchedule => AppTone.warning,
        SubMarkKind.dcManual || SubMarkKind.debtAuto => AppTone.danger,
        SubMarkKind.dueRemind || SubMarkKind.autoActivate || SubMarkKind.autoExtend => AppTone.success,
      };

  static String title(SubMarkKind k) => switch (k) {
        SubMarkKind.disableSchedule => tl('تعطيل مجدول'),
        SubMarkKind.dcManual => tl('إيقاف بتاريخ'),
        SubMarkKind.dueRemind => tl('موعد تسديد'),
        SubMarkKind.debtAuto => tl('إيقاف تلقائي للدين'),
        SubMarkKind.autoActivate => tl('تفعيل تلقائي'),
        SubMarkKind.autoExtend => tl('تمديد تلقائي'),
      };

  /// ما هي العلامة — جملةٌ واحدة.
  static String explain(SubMarkKind k) => switch (k) {
        SubMarkKind.disableSchedule => tl('عليه «التعطيل المجدول»: يُعطَّل بموعده ثمّ يعود للعمل وحده بنهايته.'),
        SubMarkKind.dcManual => tl('عليه «إيقاف بتاريخ»: بالموعد يُقرأ دينه — إن بقي عليه دين يُوقَف، وإن سدّد لا يُوقَف.'),
        SubMarkKind.dueRemind => tl('عليه «موعد تسديد» بنوع «تذكير فقط»: يصله تذكيرٌ بالتسديد ولا يُوقَف.'),
        SubMarkKind.debtAuto => tl('عليه مهلة «إيقاف المدينين»: إن لم يسدّد دينه خلال المهلة يُوقَف.'),
        SubMarkKind.autoActivate => tl('عليه «التفعيل التلقائي»: يتفعّل وحده بموعده بالدفع المختار.'),
        SubMarkKind.autoExtend => tl('عليه «التمديد التلقائي»: يُمدَّد كلّ ليلة بالنقاط إن لم يجدّد.'),
      };
}

/// العلامات بجانب الاسم — نقرةٌ عليها (لا على الكرت) تفتح ورقة الشرح.
class SubMarksRow extends StatelessWidget {
  const SubMarksRow({super.key, required this.sub, required this.marks, this.onOpen, this.gap = 6});
  final Subscriber sub;
  final List<SubMark> marks;

  /// «فتح صفحة المشترك» من الورقة — نقرة الكرت نفسها.
  final VoidCallback? onOpen;
  final double gap;

  /// عرض العلامات كما تُرسم (المختصر يقيس به مكان شارة الدين).
  static double widthOf(int n, {double gap = 6}) => n <= 0 ? 0 : n * (14 + gap);

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (marks.isEmpty) return const SizedBox.shrink();
    final label = marks.map((m) => SubMarkStyle.title(m.kind)).join('، ');
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: GestureDetector(
          key: const ValueKey('sub-marks'),
          behavior: HitTestBehavior.opaque,
          onTap: () => showSubMarksSheet(context, sub, marks, onOpen: onOpen),
          // حشوةٌ رأسيّة صغيرة تكبّر مساحة النقر ولا تغيّر ارتفاع السطر (الاسم أطول منها)
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final m in marks) ...[
                  SizedBox(width: gap),
                  Icon(SubMarkStyle.icon(m.kind), key: ValueKey('sub-mark-${m.kind.name}'), size: 14, color: SubMarkStyle.tone(m.kind).onSoft),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// ورقة الشرح: كلّ علامةٍ بأيقونتها واسمها وما هي وسطرها لهذا المشترك، وزرّ صفحته.
Future<void> showSubMarksSheet(BuildContext context, Subscriber sub, List<SubMark> marks, {VoidCallback? onOpen}) {
  final name = sub.fullName.trim().isNotEmpty ? sub.fullName.trim() : sub.username;
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (ctx) => DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.info300,
        title: tl('علامات المشترك'),
        subtitle: name,
        onClose: () => Navigator.of(ctx).pop(),
      ),
      footer: onOpen == null
          ? null
          : SheetFooterBar(
              label: tl('فتح صفحة المشترك'),
              icon: LucideIcons.userRound300,
              onPressed: () {
                Navigator.of(ctx).pop();
                onOpen();
              },
            ),
      body: Column(
        key: const ValueKey('sub-marks-sheet'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < marks.length; i++) ...[
            if (i > 0) const SizedBox(height: Sp.md),
            _MarkCard(mark: marks[i]),
          ],
          const SizedBox(height: Sp.md),
          Text(tl('تُدار من صفحة المشترك ← «المزيد»، ومن أقسامها في «الأقسام».'), style: AppType.micro(color: AppColors.textMid)),
        ],
      ),
    ),
  );
}

class _MarkCard extends StatelessWidget {
  const _MarkCard({required this.mark});
  final SubMark mark;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final tone = SubMarkStyle.tone(mark.kind);
    return Container(
      key: ValueKey('sub-mark-card-${mark.kind.name}'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.controlBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm)),
            child: Icon(SubMarkStyle.icon(mark.kind), size: 18, color: tone.onSoft),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(SubMarkStyle.title(mark.kind), style: AppType.bodyBold(color: AppColors.textHi)),
                const SizedBox(height: 2),
                Text(SubMarkStyle.explain(mark.kind), style: AppType.micro(color: AppColors.textMid)),
                if (mark.line.trim().isNotEmpty) ...[
                  const SizedBox(height: Sp.x6),
                  Text(mark.line, key: ValueKey('sub-mark-line-${mark.kind.name}'), style: AppType.microBold(color: tone.onSoft)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
