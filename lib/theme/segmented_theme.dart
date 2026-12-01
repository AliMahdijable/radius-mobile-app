import 'package:flutter/material.dart';

import 'colors.dart';
import 'look.dart';
import 'typography.dart';

/// أزرار التبديل (SegmentedButton — «محفظتي/التحويلات»، «الطلبات/المهام»، «متّصل الآن/غير متّصل»، «الإشعارات/الإعلانات»…)
/// بنمط V4 — يُستدعى داخل بناء الثيم بعد ضبط `AppColors` للوضع (فاتح/داكن).
///
/// «أساسي» = التطبيق اليوم بالبكسل ⇒ null: ثيم Material الافتراضيّ كما هو. «زجاجي» و«مودرن» ⇒ لغة [SheetSegmented] نفسها:
/// المختار بأرضيّة العلامة الخفيفة ولونها، والباقي على سطح النمط بنصّه، وحدٌّ هادئ واحد بدل الحدّ الداكن وأرضيّة Material
/// الفيروزيّة (`secondaryContainer` الافتراضيّ — كانت تخرج عن ألوان النمط).
SegmentedButtonThemeData? lookSegmentedTheme() {
  if (!Look.styled) return null;
  Color fg(Set<WidgetState> s) {
    if (s.contains(WidgetState.disabled)) return AppColors.textLow;
    return s.contains(WidgetState.selected) ? AppColors.brand : AppColors.textBody;
  }

  return SegmentedButtonThemeData(
    style: ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? AppColors.brandSoftBg : AppColors.surface,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(fg),
      iconColor: WidgetStateProperty.resolveWith(fg),
      overlayColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered)
            ? AppColors.brand.withValues(alpha: 0.08)
            : null,
      ),
      // حدّ العناصر القابلة للاختيار (بالزجاجي الفاتح داكنٌ خفيف — الأبيض يختفي على كرتٍ أبيض)
      side: WidgetStatePropertyAll(BorderSide(color: AppColors.controlBorder)),
      textStyle: WidgetStatePropertyAll(AppType.button()),
    ),
  );
}

/// مؤشّرات التحميل (الدائرة، الشريط، «اسحب للتحديث») بنمط V4 — «زجاجي» و«مودرن»: طرفا القوس مدوّران، ومسار الشريط بأرضيّة العلامة
/// الخفيفة، وفقّاعة السحب على سطح النمط؛ اللون العلامة كما هو (من يمرّر لوناً يبقى لونه). «أساسي» ⇒ null: كما هو اليوم.
ProgressIndicatorThemeData? lookProgressTheme() {
  if (!Look.styled) return null;
  return ProgressIndicatorThemeData(
    color: AppColors.brand,
    strokeCap: StrokeCap.round,
    linearTrackColor: AppColors.brandSoftBg,
    refreshBackgroundColor: AppColors.surfaceSheet,
  );
}
