import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../../services/phone_filter.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// «رقم الهاتف» على الحاسبة: ما يحتاجه زرّ رأس عمود «الهاتف» — عدد كلّ خيار، والمختار، وما يُستدعى عند التغيير.
class PhoneColumnFilter {
  const PhoneColumnFilter({required this.view, required this.value, required this.onChanged, this.onOpened});

  /// الأعداد وسطرها ([PhoneFilterView]) — دالّةٌ تُحسب حين تُفتح القائمة وحدها (لا مع كلّ بناءٍ للشاشة). أعدادٌ null (الأرقام الثانية
  /// لم تُعرف بعد، أو عدّادات الحساب الكبير لم تصل أو تعذّرت): القائمة تقول السبب ولا تعرض خياراً.
  final PhoneFilterView Function() view;

  /// عند فتح القائمة (الحساب الكبير يجدّد عدّاداته من الخادم).
  final VoidCallback? onOpened;
  final PhoneFilter? value;
  final ValueChanged<PhoneFilter?> onChanged;
}

/// فلتر «رقم الهاتف» داخل رأس عمود «الهاتف» نفسه بجدول الحاسبة (١٢ ديسمبر — «…والحاسوب كذلك»): الفلتر يسكن رأس القائمة داخل
/// إطارها، لا صندوقاً خامساً بصفّ البحث (صفّ الفلاتر ممتلئ: صندوقٌ آخر يضيّق حقل البحث أو يكسر الصفّ على نافذة 1440).
///
/// - بلا اختيار: رمز تصفيةٍ صغير بعد كلمة «الهاتف».
/// - باختيار: حبّةٌ بلون العلامة تحمل اسمه القصير («بلا رقم») — والنقر عليها يفتح القائمة نفسها لتغييره أو إلغائه.
class PhoneFilterHeadButton extends StatelessWidget {
  const PhoneFilterHeadButton({super.key, required this.filter});

  static const buttonKey = ValueKey<String>('desk-phone-filter');

  final PhoneColumnFilter filter;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final v = filter.value;
    return PopupMenuButton<int>(
      key: buttonKey,
      tooltip: v == null ? tl('تصفية برقم الهاتف') : tl('تصفية برقم الهاتف: {0}', [PhoneFilters.label(v)]),
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      padding: EdgeInsets.zero,
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(R.pill),
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 320, maxHeight: 420),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.md),
        side: BorderSide(color: AppColors.border),
      ),
      // 0 = «كلّ المشتركين»، ثمّ الخيارات بترتيب [PhoneFilter.values]
      onSelected: (i) => filter.onChanged(i == 0 ? null : PhoneFilter.values[i - 1]),
      onOpened: filter.onOpened,
      itemBuilder: (_) {
        final view = filter.view();
        final counts = view.counts;
        final items = <(PhoneFilter?, String)>[
          (null, tl('كلّ المشتركين')),
          if (counts != null)
            for (final f in PhoneFilter.values) (f, view.labelOf(f)),
        ];
        return [
          for (var i = 0; i < items.length; i++)
            PopupMenuItem<int>(
              value: i,
              height: 40,
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: items[i].$1 == v ? Icon(LucideIcons.check300, size: 16, color: AppColors.brandAccent) : null,
                  ),
                  Expanded(
                    child: Text(
                      items[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body(color: AppColors.textHi).copyWith(
                        fontSize: 14,
                        fontWeight: items[i].$1 == v ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // الأرقام الثانية لم تُعرف بعد: السبب مكان الخيارات (لا عدّ يُعدّ فيه صاحب الرقم الثاني «بلا رقم»)
          if (counts == null)
            PopupMenuItem<int>(
              enabled: false,
              height: 40,
              child: Text(
                view.note,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 13),
              ),
            ),
        ];
      },
      child: v == null
          ? SizedBox(
              width: 26,
              height: 26,
              child: Icon(LucideIcons.funnel300, size: 15, color: AppColors.textMid),
            )
          : Container(
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
              decoration: Look.decor(BoxDecoration(
                color: AppColors.brandSoftBg,
                borderRadius: BorderRadius.circular(R.pill),
                border: Border.all(color: AppColors.brandSoftBorder),
              )),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.funnel300, size: 12, color: AppColors.brandAccent),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      PhoneFilters.short(v),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.muted(color: AppColors.brandOnSoft).copyWith(fontSize: 11.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
