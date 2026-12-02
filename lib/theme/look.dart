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

  /// النمط المختار «مودرن»؟ (المالك: «اي كمّل بالمودرن») — كروتٌ بيضاء بلا حدود بظلٍّ ناعمٍ واسع على رماديٍّ بارد، زوايا أكبر،
  /// أرقامٌ أكبر، وشريطٌ سفليّ أبيض عائم بكبسولةٍ مليئة للتبويب النشط.
  static bool get modern => AppColors.style == AppStyle.modern;

  /// نمطٌ يرسم الكروت بطريقته (زجاجي أو مودرن)؛ «أساسي» كما كان.
  static bool get styled => glass || modern;

  /// حجم رقمٍ كبير (مبلغ، أيّام): «مودرن» أكبر بنحو الخُمس (بخطوات نصف نقطة)؛ غيره كما هو. المبالغ داخل FittedBox فلا تُقصّ.
  static double num(double size) => modern ? (size * 1.18 * 2).roundToDouble() / 2 : size;

  /// البقع: (لونٌ بشفافيّته، مركزٌ نسبيّ، نصف قطرٍ نسبيّ) — فاتح ثمّ داكن.
  // أخفّ بطلب المالك («الخلفيه خففها اكثر»): بقعٌ أفتح بشفافيّة ٣٢–٤٠٪ ونصف قطرٍ أوسع فلا حدود ظاهرة.
  // «الضوء من فوق» (إعادة النظر بمراجع Liquid Glass، ١ ديسمبر): الشفق يتركّز أعلى الشاشة خلف الرأس والأزرار الزجاجيّة — هناك يُرى
  // الزجاج — ويهدأ نحو الأسفل حيث المحتوى؛ بقعةٌ ثالثة خافتة أسفلاً تُبقي الشريط العائم على شيءٍ يكسره.
  static const List<(Color, Alignment, double)> _blobsLight = [
    (Color(0x70A8E6CF), Alignment(0.9, -1.05), 1.05), // نعناع — أعلى اليمين
    (Color(0x66A9D3F5), Alignment(-0.95, -0.75), 1.0), // سماويّ — أعلى اليسار
    (Color(0x38CFC6F3), Alignment(0.2, 1.1), 0.95), // لافندر خافت — الأسفل
  ];
  static const List<(Color, Alignment, double)> _blobsDark = [
    (Color(0x700E5C45), Alignment(0.9, -1.05), 1.05), // زمرّديّ
    (Color(0x6627307A), Alignment(-0.95, -0.75), 1.0), // نيليّ
    (Color(0x3D0B4A5E), Alignment(0.2, 1.1), 0.95), // فيروزيّ خافت
  ];

  static List<(Color, Alignment, double)> get blobs => AppColors.isDark ? _blobsDark : _blobsLight;

  // ── شكل الكرت الزجاجيّ (المالك: «ركز بالدزاين والمشكال والحدود») ─────────────────────────────────────────────────────────
  // زوايا من سلّمٍ موحّد بدل الخليط (١٢/١٦/٢٠)، حافّةٌ بيضاء، وظلٌّ ناعم يرفعه نهاراً.

  /// زاوية الكرت: «زجاجي» ١٤/١٨/٢٢، «مودرن» ١٦/٢٠/٢٤ (أنعم وأوسع)؛ «أساسي»: [r] كما هي.
  static double radius(double r) => r >= 40 // كبسولةٌ (R.pill) تبقى كبسولة
      ? r
      : glass
          ? (r <= 12 ? 14 : (r <= 17 ? 18 : 22))
          : modern
              ? (r <= 12 ? 16 : (r <= 17 ? 20 : 24))
              : r;

  /// ظلّ الكرت: «زجاجي» نهاراً ظلٌّ ناعم (وبالأهمّيّة — [shadowFor])، «مودرن» قريبٌ حادّ + بعيدٌ واسع؛ ليلاً بلا ظلّ.
  static List<BoxShadow> get cardShadow => AppColors.isDark
      ? const []
      : modern
          // «مودرن»: الكرت بلا حدّ — ظلّان يحدّدانه: قريبٌ حادّ وبعيدٌ واسع (أبيض على رماديّ بارد).
          ? const [
              BoxShadow(color: Color(0x0D101828), blurRadius: 3, offset: Offset(0, 1)),
              BoxShadow(color: Color(0x12101828), blurRadius: 28, offset: Offset(0, 10)),
            ]
          : const [BoxShadow(color: Color(0x0F0B1220), blurRadius: 14, offset: Offset(0, 4))];

  /// «زجاجي»: الظلّ بأهمّيّة الكرت (من زاويته الأصليّة): الكبير (≥ ٢٠) أعمق، المتوسّط ناعم، الصفّ (≤ ١٢) بلا ظلّ — لا ظلٌّ واحدٌ
  /// تحت كلّ شيء.
  static List<BoxShadow> shadowFor(double r) {
    if (r >= 40) return const []; // كبسولة (شريحة، زرّ) — تحكّمٌ لا كرت
    if (!glass || AppColors.isDark) return cardShadow;
    if (r <= 12) return const [];
    if (r >= 20) return const [BoxShadow(color: Color(0x170B1220), blurRadius: 26, offset: Offset(0, 10))];
    return cardShadow;
  }

  /// ظلّ كرت المصغّرات (مصغّر «نمط التصميم» بالإعدادات): ناعمٌ قصير بالزجاجي والمودرن نهاراً، ولا شيء بالأساسي وليلاً.
  static List<BoxShadow> get thumbShadow => !styled || AppColors.isDark
      ? const []
      : const [BoxShadow(color: Color(0x1F101828), blurRadius: 6, offset: Offset(0, 2))];

  /// أرضيّة كرت المحتوى في «زجاجي»: شبه صلبة (المحتوى طبقةٌ مقروءة، والزجاج للتنقّل والأزرار) بلمعةٍ من فوق.
  static Gradient get contentFill => AppColors.isDark
      ? const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xF21D2636), Color(0xEB161E2C)])
      : const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFAFFFFFF), Color(0xE6FFFFFF)]);

  /// حافّة الكرت في «زجاجي»: فاتحةٌ من فوق (انعكاس الضوء) وأخفت من تحت.
  static GlassRim get contentRim => AppColors.isDark
      ? const GlassRim(hi: Color(0x33FFFFFF), lo: Color(0x0FFFFFFF))
      : const GlassRim(hi: Color(0xFFFFFFFF), lo: Color(0x140B1220));

  /// زخرفة كرت: «أساسي» تعود **كما هي حرفاً**. «زجاجي»: أرضيّة المحتوى ([contentFill]) إن كانت سطحاً عاديّاً (لونٌ آخر — تحديد،
  /// حالة — يبقى)، الحافّة المتدرّجة إن كانت الحافّة المحايدة، زاويةٌ من السلّم، وظلٌّ بالأهمّيّة. «مودرن»: كرتٌ أبيض بلا حدٍّ بظلّه.
  /// [shadow] false داخل Material (يُقصّ الظلّ فيوضع خارجه بـ[shadowed]). [inner]: زخرفةٌ داخل Material لونُه [materialFill] — بلا
  /// لونٍ أصلاً (اللون كان على Material)، فتأخذ أرضيّة الكرت هنا (وإلّا ظهر الشفق من خلال الكرت رماديّاً).
  /// [animated]: داخل AnimatedContainer — الحافّة المتدرّجة (GlassRim) لا تتحوّل بالتحريك (BoxBorder.lerp يقبل Border وحدها)، فتُرسم
  /// حافّةً عاديّة بلونها الأعلى.
  static BoxDecoration decor(BoxDecoration d, {bool shadow = true, bool inner = false, bool animated = false}) {
    if (!styled) return d;
    final plainFill = d.color == AppColors.surface || d.color == AppColors.card || (inner && d.color == null);
    final b = d.border;
    final plainBorder = b is Border && b.top.color == AppColors.border;
    // الزاوية تُحوَّل حين تكون واحدةً بالأركان الأربعة وحدها — زوايا مختلفة (رأس ورقةٍ مدوّر من فوق) تبقى كما هي.
    final br = d.borderRadius;
    final uniform = br is BorderRadius && br.topLeft == br.topRight && br.topLeft == br.bottomLeft && br.topLeft == br.bottomRight && br.topLeft.x == br.topLeft.y;
    final r = uniform ? br.topLeft.x : null;
    final shadows = shadow ? shadowFor(r ?? 16) : d.boxShadow;
    if (glass) {
      return BoxDecoration(
        color: plainFill ? null : d.color,
        gradient: plainFill ? contentFill : d.gradient,
        image: d.image,
        border: plainBorder ? (animated ? Border.all(color: contentRim.hi) : contentRim) : d.border,
        borderRadius: r == null ? d.borderRadius : BorderRadius.circular(radius(r)),
        boxShadow: shadows,
        shape: d.shape,
      );
    }
    // «مودرن»: الحدّ المحايد يُحذف — الظلّ يحدّد الكرت.
    return BoxDecoration(
      color: plainFill ? AppColors.card : d.color,
      image: d.image,
      gradient: d.gradient,
      border: plainBorder ? null : d.border,
      borderRadius: r == null ? d.borderRadius : BorderRadius.circular(radius(r)),
      boxShadow: shadows,
      backgroundBlendMode: d.backgroundBlendMode,
      shape: d.shape,
    );
  }

  // ── البطاقة الخضراء (brandSurface): الهويّة الأبرز — بطاقة المشترك، ملخّص الأوراق، رمز الوكيل ─────────────────────

  /// أعلى تدرّج البطاقة الخضراء: أفتح من #103D2E بدرجة — لمعةٌ من فوق، والنصّ الثانويّ الأبيض (٦٠٪) عليه ≥ ٤٫٥:١ (palette_contrast_test).
  static const Color heroTop = Color(0xFF15493A);

  /// أسفله: أعمق بدرجة — يعطي البطاقة ثقلاً من تحت.
  static const Color heroDeep = Color(0xFF0C3326);

  /// البطاقة الخضراء الكبيرة: «زجاجي» تدرّجٌ بلون العلامة نفسه (لمعةٌ من فوق ← عمقٌ من تحت) بحافّةٍ مضيئة من فوق وظلٍّ أخضر ناعم؛
  /// «مودرن» تدرّجٌ هادئ وظلٌّ أخضر واسع؛ «أساسي» [d] حرفاً. والزاوية الموحّدة بسلّم النمط ([radius]).
  static BoxDecoration brandFill(BoxDecoration d) {
    if (!styled) return d;
    final br = d.borderRadius;
    final uniform = br is BorderRadius && br.topLeft == br.topRight && br.topLeft == br.bottomLeft && br.topLeft == br.bottomRight && br.topLeft.x == br.topLeft.y;
    final corners = uniform ? BorderRadius.circular(radius(br.topLeft.x)) : d.borderRadius;
    final dark = AppColors.isDark;
    if (glass) {
      return BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [heroTop, AppColors.brandSurface, heroDeep],
          stops: [0, 0.55, 1],
        ),
        border: const GlassRim(hi: Color(0x40FFFFFF), lo: Color(0x0AFFFFFF)),
        borderRadius: corners,
        boxShadow: dark ? null : const [BoxShadow(color: Color(0x30103D2E), blurRadius: 24, offset: Offset(0, 10))],
      );
    }
    return BoxDecoration(
      gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [heroTop, AppColors.brandSurface]),
      borderRadius: corners,
      boxShadow: dark ? null : const [BoxShadow(color: Color(0x2B103D2E), blurRadius: 30, offset: Offset(0, 12))],
    );
  }

  /// لون Material الذي يحمل كرتاً تُرسم أرضيّته بـ[decor] داخله: في «زجاجي» شفّاف (الأرضيّة المتدرّجة في الداخل)، وغيره كما كان.
  static Color materialFill(Color c) => glass ? const Color(0x00FFFFFF) : c;

  // ── الزجاج للتنقّل والأزرار (Liquid Glass): الشريط السفليّ، أزرار الرأس، العدسة ─────────────────────────────────────────

  /// زجاج الأزرار العائمة: تعبئةٌ شفّافة بلمعةٍ من فوق (فوقها طمسٌ حقيقيّ بـ[LookBar]).
  static Gradient get controlFill => AppColors.isDark
      ? const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x2EFFFFFF), Color(0x14FFFFFF)])
      : const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB3FFFFFF), Color(0x73FFFFFF)]);

  /// حافّة الزجاج العائم: انعكاسٌ قويّ من فوق.
  /// «زجاجي» بمكتبة الزجاج السائل (٣ ديسمبر): جسم كبسولة الشريط السفليّ — أكثف من إعداد أبل لوضوح التسميات فوق ما يمرّ تحتها (بالداكن
  /// كان نصّ البطاقة يُقرأ بين التسميات) — وعدسة التبويب النشط: لمسةٌ بلون العلامة بالفاتح، وزجاجٌ أفتح بالداكن (افتراضها كتلةٌ سوداء).
  static Color get navPlatterGlass => AppColors.isDark ? AppColors.surface.withValues(alpha: 0.72) : const Color(0xDDF8F8F8);
  static Color get navLensTint => AppColors.isDark ? const Color(0xFFFFFFFF).withValues(alpha: 0.12) : AppColors.brand.withValues(alpha: 0.08);

  static GlassRim get controlRim => AppColors.isDark
      ? const GlassRim(hi: Color(0x59FFFFFF), lo: Color(0x14FFFFFF))
      : const GlassRim(hi: Color(0xFFFFFFFF), lo: Color(0x40FFFFFF));

  /// «العدسة» خلف التبويب النشط في الشريط الزجاجيّ.
  static Gradient get lensFill => AppColors.isDark
      ? const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x38FFFFFF), Color(0x1AFFFFFF)])
      : const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xF2FFFFFF), Color(0xA6FFFFFF)]);

  /// عنصر قائمةٍ جانبيّة (الحاسبة) في «زجاجي»: المختار عدسةٌ كعدسة الشريط السفليّ، والمرور تعبئةٌ خفيفة.
  /// الحافّة [Border] عاديّة (لا [GlassRim]) لأنّها تُحرَّك بـAnimatedContainer.
  static BoxDecoration navItem({required bool selected, required bool hover, required double radius}) => BoxDecoration(
        gradient: selected ? lensFill : null,
        color: selected ? null : (hover ? AppColors.surfaceSunken : const Color(0x00FFFFFF)),
        border: Border.all(color: selected ? controlRim.hi : const Color(0x00FFFFFF)),
        borderRadius: BorderRadius.circular(Look.radius(radius)),
        boxShadow: selected && !AppColors.isDark
            ? const [BoxShadow(color: Color(0x140B1220), blurRadius: 12, offset: Offset(0, 4))]
            : null,
      );

  /// كرتٌ مبنيّ بـMaterial (للنقر): ظلّه خارجه لأنّ Material يقصّ ما بداخله. خارج «زجاجي»: [child] حرفاً.
  static Widget shadowed({required double radius, required Widget child}) => !styled
      ? child
      : DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.radius(radius)), boxShadow: cardShadow),
          child: child,
        );

  /// الشريط السفليّ في «مودرن»: أبيض عائم بظلٍّ واسع (ليلاً حافّةٌ خافتة بدل الظلّ على الأسود).
  static List<BoxShadow> get modernBarShadow => AppColors.isDark
      ? const []
      : const [BoxShadow(color: Color(0x1A101828), blurRadius: 30, offset: Offset(0, 10))];
  static Color get modernBarEdge => AppColors.isDark ? const Color(0x14FFFFFF) : const Color(0x00FFFFFF);

  /// الكبسولة الزجاجيّة للشريط السفليّ: لونها الشفّاف وظلّها.
  static Color get capsuleTint => AppColors.isDark ? const Color(0x2E1A2232) : const Color(0x73FFFFFF);
  static Color get capsuleShadow => AppColors.isDark ? const Color(0x66000000) : const Color(0x1F0B1220);
}

/// علامة الحالة الفارغة («ماكو بيانات») بهويّة النمط (١ ديسمبر): «زجاجي» دائرةٌ زجاجيّة بحافّةٍ مضيئة داخل هالةٍ خضراء خافتة؛
/// «مودرن» دائرةٌ بيضاء بظلّها داخل الهالة. «أساسي» لا يستعملها (يبقى رسمه كما كان — المستدعي يختار بـ[Look.styled]).
class LookEmptyMark extends StatelessWidget {
  const LookEmptyMark({super.key, required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final dark = AppColors.isDark;
    return Container(
      width: 92,
      height: 92,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.brandSoftBg.withValues(alpha: dark ? 0.55 : 0.45), shape: BoxShape.circle),
      child: Container(
        width: 64,
        height: 64,
        alignment: Alignment.center,
        decoration: Look.glass
            ? BoxDecoration(gradient: Look.controlFill, border: Look.controlRim, shape: BoxShape.circle, boxShadow: Look.thumbShadow)
            : BoxDecoration(color: AppColors.card, shape: BoxShape.circle, boxShadow: dark ? null : Look.cardShadow),
        child: Icon(icon, size: 26, color: AppColors.brand),
      ),
    );
  }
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
  const LookBar({super.key, required this.child, this.borderRadius = BorderRadius.zero, this.sigma = 18});

  final Widget child;
  final BorderRadius borderRadius;

  /// شدّة الطمس — الشريط العائم أقوى (٢٤) ليُقرأ زجاجاً فوق المحتوى.
  final double sigma;

  @override
  Widget build(BuildContext context) {
    if (!Look.glass) return child;
    // «تباين عالٍ» بالهاتف ⇒ بلا طمس (الشريط يرسم لونه وحده) — بديل «تقليل الشفافيّة».
    if (MediaQuery.maybeHighContrastOf(context) ?? false) return child;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: child,
      ),
    );
  }
}

/// خلفيّة رأسٍ مثبّت في «زجاجي» بأسلوب «حافّة التمرير» (iOS): لا شيء والصفحة ساكنة — الشفق يظهر من تحت الرأس كاملاً بلا حافّة —
/// وزجاجٌ مضبَّب (طمس + appBar الشفّاف + خطٌّ رفيع تحته) حين يمرّ المحتوى تحته. التبدّل بشفافيّةٍ قصيرة، وبلا حركة مع «تقليل الحركة»؛
/// وساكناً لا يُرسم الطمس أصلاً (شفافيّة صفر).
class LookScrollEdge extends StatelessWidget {
  const LookScrollEdge({super.key, required this.visible});

  /// المحتوى تحت الرأس الآن؟
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: still ? Duration.zero : const Duration(milliseconds: 180),
        child: LookBar(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.appBar,
              border: Border(bottom: BorderSide(color: AppColors.divider, width: 0.5)),
            ),
          ),
        ),
      ),
    );
  }
}

/// غلاف انتقال الصفحات في «زجاجي»: كلّ صفحةٍ تُرسم فوق خلفيّتها هي — فلا تظهر الصفحة السابقة من خلال الجديدة أثناء الانتقال
/// (الصفحات شفّافة في هذا النمط).
class LookPageTransitionsBuilder extends PageTransitionsBuilder {
  const LookPageTransitionsBuilder(this.inner);

  final PageTransitionsBuilder inner;

  // كلّ ما يعرّفه الباني الداخليّ يمرّ كما هو (حركة الصفحة السابقة في iOS، ومدّتا الانتقال) — الغلاف يضيف الخلفيّة وحدها.
  @override
  DelegatedTransitionBuilder? get delegatedTransition => inner.delegatedTransition;

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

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

/// حافّةٌ متدرّجة للزجاج: [hi] من أعلى إلى [lo] من أسفل — انعكاس الضوء على حافّة الزجاج. ترسم خطّاً واحداً بعرض [width] على شكل
/// الصندوق (مستطيلٌ بزواياه أو دائرة).
class GlassRim extends BoxBorder {
  const GlassRim({required this.hi, required this.lo, this.width = 1});

  final Color hi;
  final Color lo;
  final double width;

  @override
  BorderSide get top => BorderSide(color: hi, width: width);

  @override
  BorderSide get bottom => BorderSide(color: lo, width: width);

  @override
  bool get isUniform => true;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(width);

  @override
  ShapeBorder scale(double t) => GlassRim(hi: hi, lo: lo, width: width * t);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => Path()..addRect(rect.deflate(width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRect(rect);

  @override
  void paint(Canvas canvas, Rect rect,
      {TextDirection? textDirection, BoxShape shape = BoxShape.rectangle, BorderRadius? borderRadius}) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [hi, lo]).createShader(rect);
    final r = rect.deflate(width / 2);
    if (shape == BoxShape.circle) {
      canvas.drawCircle(r.center, r.shortestSide / 2, paint);
      return;
    }
    canvas.drawRRect((borderRadius ?? BorderRadius.zero).toRRect(r), paint);
  }

  @override
  bool operator ==(Object other) => other is GlassRim && other.hi == hi && other.lo == lo && other.width == width;

  @override
  int get hashCode => Object.hash(hi, lo, width);
}

/// لمسة الضغط (V4 — «الحركة واللمسات»): في «زجاجي» و«مودرن» يصغر الكرت ٢٪ ما دام الإصبع عليه ويعود حين يُرفع — حركةٌ تجيب فعل
/// المستخدم لا زخرفة. تُلغى حين يتحرّك الإصبع (تمرير) أو مع «تقليل الحركة»، ولا تمسّ النقر نفسه (Listener يمرّر كلّ شيء). «أساسي»:
/// [child] حرفاً.
class LookPress extends StatefulWidget {
  const LookPress({super.key, required this.child});

  final Widget child;

  @override
  State<LookPress> createState() => _LookPressState();
}

class _LookPressState extends State<LookPress> {
  bool _down = false;
  Offset? _at;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (!Look.styled) return widget.child;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Listener(
      onPointerDown: (e) {
        _at = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        if (_at != null && (e.position - _at!).distance > 8) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down && !still ? 0.98 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
