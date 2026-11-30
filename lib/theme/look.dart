import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_look.dart';
import 'colors.dart';

/// «زجاجي» (تصميم V4 — المالك ٣٠ نوفمبر: «بدله سويه بنمط زجاجي أوريد تصميم زجاجي. يعني يصير أساسي وزجاجي ومودرن»).
///
/// ثلاث قطع: [LookBackdrop] خلفيّة «شفق» ناعمة (ثلاث بقعٍ متدرّجة فوق لونٍ أساس) تُرسم تحت كلّ صفحة؛ كروتٌ شفّافة
/// ([AppColors.card]) بحافّةٍ بيضاء فوقها؛ و[LookBar] للأشرطة الثابتة (الرأس المثبّت، الشريط السفليّ) — زجاجٌ مضبَّب حقيقيّ بطمسٍ
/// لما يمرّ تحته. الطمس للأشرطة وحدها لا لكلّ كرت: طمسٌ بكلّ كرتٍ في قائمةٍ تتمرّر يُثقل الهواتف الضعيفة، والخلفيّة ناعمةٌ أصلاً
/// فالكرت الشفّاف فوقها يُقرأ زجاجاً. العتبات (النصّ فوق الكرت فوق أسوأ بقعة) مفحوصة بـtest/look_test.dart.
///
/// كلّه في «زجاجي» وحده ([Look.glass]) — «أساسي» و«مودرن» يرسمان كما كانا (الأغلفة تعيد ابنها حرفاً).
class Look {
  Look._();

  /// النمط المختار «زجاجي»؟
  static bool get glass => AppColors.style == AppStyle.glass;

  /// البقع: (لونٌ بشفافيّته، مركزٌ نسبيّ، نصف قطرٍ نسبيّ) — فاتح ثمّ داكن.
  // أخفّ بطلب المالك («الخلفيه خففها اكثر»): بقعٌ أفتح بشفافيّة ٣٢–٤٠٪ ونصف قطرٍ أوسع فلا حدود ظاهرة.
  static const List<(Color, Alignment, double)> _blobsLight = [
    (Color(0x66A8E6CF), Alignment(0.95, -0.85), 1.2), // نعناع — أعلى اليمين
    (Color(0x61A9D3F5), Alignment(-1.0, 0.05), 1.15), // سماويّ — منتصف اليسار
    (Color(0x52CFC6F3), Alignment(0.8, 0.95), 1.1), // لافندر — أسفل اليمين
  ];
  static const List<(Color, Alignment, double)> _blobsDark = [
    (Color(0x660E5C45), Alignment(0.95, -0.85), 1.2), // زمرّديّ
    (Color(0x5C27307A), Alignment(-1.0, 0.05), 1.15), // نيليّ
    (Color(0x520B4A5E), Alignment(0.8, 0.95), 1.1), // فيروزيّ
  ];

  static List<(Color, Alignment, double)> get blobs => AppColors.isDark ? _blobsDark : _blobsLight;

  /// الكبسولة الزجاجيّة للشريط السفليّ: لونها الشفّاف وظلّها.
  static Color get capsuleTint => AppColors.isDark ? const Color(0x2E1A2232) : const Color(0x73FFFFFF);
  static Color get capsuleShadow => AppColors.isDark ? const Color(0x66000000) : const Color(0x1F0B1220);
}

/// خلفيّة الشفق تحت [child] — في «زجاجي» وحده؛ غيره يعيد [child] حرفاً.
class LookBackdrop extends StatelessWidget {
  const LookBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!Look.glass) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        const Positioned.fill(child: IgnorePointer(child: _Aurora())),
        child,
      ],
    );
  }
}

class _Aurora extends StatelessWidget {
  const _Aurora();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(color: AppColors.bgSolid),
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final (color, at, r) in Look.blobs)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: at,
                    radius: r,
                    colors: [color, color.withValues(alpha: 0)],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// شريطٌ ثابت فوق محتوى يتمرّر (رأسٌ مثبّت، الشريط السفليّ): في «زجاجي» زجاجٌ مضبَّب — طمسٌ لما تحته ثمّ لونٌ شفّاف وحافّة؛
/// وفي غيره يعيد [child] حرفاً (الشريط يلوّن نفسه كما كان).
class LookBar extends StatelessWidget {
  const LookBar({super.key, required this.child, this.borderRadius = BorderRadius.zero});

  final Widget child;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    if (!Look.glass) return child;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: child,
      ),
    );
  }
}

/// غلاف انتقال الصفحات في «زجاجي»: كلّ صفحةٍ تُرسم فوق خلفيّتها هي — فلا تظهر الصفحة السابقة من خلال الجديدة أثناء الانتقال
/// (الصفحات شفّافة في هذا النمط).
class LookPageTransitionsBuilder extends PageTransitionsBuilder {
  const LookPageTransitionsBuilder(this.inner);

  final PageTransitionsBuilder inner;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      inner.buildTransitions(route, context, animation, secondaryAnimation, LookBackdrop(child: child));
}
