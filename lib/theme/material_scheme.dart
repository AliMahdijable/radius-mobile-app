import 'package:flutter/material.dart';

import 'colors.dart';

/// ألوان أدوات Material الجاهزة من لوحة التطبيق — مصدرٌ واحد لثيم التطبيق (`main.dart`) ولثيم الاختبارات (`sim_harness.dart`)؛
/// تُستدعى داخل بناء الثيم بعد ضبط `AppColors` للوضع (فاتح/داكن).
///
/// كلّ دورٍ لا يُعطى هنا يأخذ افتراض Material: الثانويّ `#03DAC6` فيروزيّ، ومنه يأخذ الزرّ المختار بصفوف الخيارات (ChoiceChip ·
/// FilterChip · SegmentedButton) ومسارُ شريط التقدّم و«ص/م» بمنتقي الوقت (المالك ٢٦ ديسمبر: زرّ «عرض القناة» المختار فيروزيّ،
/// ليس من ألوان التطبيق). فالأدوار الثانويّة كلّها بلون العلامة: أرضيّتها الخفيفة، والنصّ المقروء فوقها بالوضعين.
ColorScheme appColorScheme(Brightness brightness) {
  // المُنشئ نفسه لا `copyWith` على الافتراضيّ: ذاك يثبّت ما لم يُعطَ على ألوان Material (الحاويات البنفسجيّة) بدل أن يتبع ألواننا.
  final make = brightness == Brightness.dark ? ColorScheme.dark : ColorScheme.light;
  return make(
    primary: AppColors.brand,
    onPrimary: AppColors.onBrand,
    secondary: AppColors.brand,
    onSecondary: AppColors.onBrand,
    secondaryContainer: AppColors.brandSoftBg,
    onSecondaryContainer: AppColors.brandOnSoft,
    tertiary: AppColors.brand,
    onTertiary: AppColors.onBrand,
    tertiaryContainer: AppColors.brandSoftBg,
    onTertiaryContainer: AppColors.brandOnSoft,
    surface: AppColors.surface,
    onSurface: AppColors.textHi,
    error: AppColors.error,
  );
}

/// إطار الأزرار الصغيرة الجاهزة (ChoiceChip · FilterChip · InputChip · ActionChip) كأزرار الترتيب بالتقارير: المختار بحدّ العلامة،
/// والباقي بحدٍّ هادئ بدل الأسود (الأبيض بالداكن) الافتراضيّ. الإطار وحده: الأرضيّة والنصّ من [appColorScheme]، وسُمك الحدّ كما
/// كان (منه مقاس الزرّ)؛ والمعطَّل يبقى باهتاً. من يعطي إطاره بـ`side` يبقى له — أمّا المرسوم داخل `shape` فيغلبه هذا.
ChipThemeData appChipTheme() {
  final on = BorderSide(color: AppColors.brand);
  final off = BorderSide(color: AppColors.controlBorder);
  return ChipThemeData(
    side: WidgetStateBorderSide.resolveWith((s) {
      if (s.contains(WidgetState.disabled)) return null;
      return s.contains(WidgetState.selected) ? on : off;
    }),
  );
}
