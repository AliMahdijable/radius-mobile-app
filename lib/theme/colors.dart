import 'package:flutter/material.dart';

import 'app_look.dart';

/// نظام الألوان — مشتقّ من مخطّط إعادة تصميم شاشتَي المشتركين (2026-08-29).
///
/// ── ما الذي تغيّر عن اللوحة السابقة ─────────────────────────────────
/// اللوحة القديمة كانت أخضر `#2D5F47` فوق رماديّات مائلة للأزرق
/// (hue 210-220 من طيف Tailwind). اللوحة الجديدة **أخضر-محايد بالكامل**:
/// كلّ رماديّاتها مائلة للأخضر/الزيتوني (hue 80-150)، وأخضرها درجتان
/// لا واحدة:
///   • `brand` #103D2E  = Brand Fill  — تعبئة الأزرار الأساسيّة، البطاقة
///     الداكنة، الشريحة المفعّلة، FAB، التبويب النشط. (12.15:1 مع الأبيض)
///   • `brandLight` #16624A = Brand Accent — أيقونات الكروت، الروابط،
///     قيم النجاح، أزرار المال الإيجابيّة. (7.29:1 مع الأبيض)
///
/// ── العائلات الدلاليّة ──────────────────────────────────────────────
/// كلّ عائلة (نجاح/تحذير/خطر/براند) مفكوكة إلى أربع رتب صريحة:
///   fill · softBg · softBorder · onSoft
/// وهذا بالضبط ما جعل اشتقاق الوضع الداكن ممكناً بلا إعادة تصميم.
///
/// ── الوضع الداكن ────────────────────────────────────────────────────
/// المخطّط فاتح فقط، لكنّه يحمل نظام dark مصغّراً داخله: بطاقة الهويّة
/// الخضراء #103D2E مع طبقات `white .09/.14/.16` للارتفاع و`white
/// .5/.6/.65/.8` لسلّم النصّ. عُمّم المنطق نفسه على الشاشة كلّها، وانتقلت
/// الأسطح الداكنة من hue أزرق (#0F1419) إلى hue أخضر (#0E1512) لتطابق
/// شخصيّة الفاتح. كلّ تباين أدناه محسوب: نصوص الجسم ≥ 4.5:1 وتعبئات
/// الأزرار ≥ 5:1 مع الأبيض و≥ 3:1 مع السطح خلفها.
///
/// ── الأسماء المحفوظة ───────────────────────────────────────────────
/// `brand` `brandDark` `brandLight` `error` `bg` `surface` `surfaceInput`
/// `border` `borderStrong` `textHi` `textMid` `textLow` — كلّها باقية
/// بأسمائها (2,500+ استدعاء في lib/) وتغيّرت قيمها فقط. التوكنات الجديدة
/// إضافة صرفة لا تكسر أيّ callsite.
/// رموز اللون التي تتبدّل بـ«نمط التصميم» (V4) — بأسماء getters [AppColors] نفسها.
enum _T { anomaly, anomalySoftBg, appBar, bg, bgSolid, border, borderSoft, borderStrong, brand, brandDark, brandLight, brandOnSoft, brandSoftBg, brandSoftBorder, card, channelAppSoftBg, channelTelegramSoftBg, channelWhatsAppSoftBg, chartLine, dangerBorderCard, dangerOnSoft, dangerSoftBg, dangerSoftBorder, divider, dividerStrong, error, errorFill, grabber, info, infoSoftBg, infoSoftBorder, pageSurface, success, successDot, successFill, successSoftBg, successSoftBorder, surface, surfaceDisabled, surfaceInput, surfaceSheet, textBody, textHi, textHint, textLabel, textLow, textMid, textPlaceholder, warning, warningOnSoft, warningSoftBg, warningSoftBorder }

class AppColors {
  AppColors._();

  static bool _isDark = false;

  /// تُنادى من `main.dart` قبل كل بناء لـ`MaterialApp` حتى تُحلّ الـgetters
  /// أدناه على اللوحة الصحيحة أثناء الرسم. لا تفعل شيئاً إن لم تتغيّر القيمة.
  static bool setDarkMode(bool dark) {
    if (_isDark == dark) return false;
    _isDark = dark;
    return true;
  }

  static bool get isDark => _isDark;

  static AppStyle _style = AppStyle.classic;

  /// «نمط التصميم» (V4، ٣٠ نوفمبر) — يُضبط من `main.dart` مع الوضع الداكن قبل كلّ بناء لـ`MaterialApp`. كلاسيك = القيم أدناه
  /// نفسها؛ ألوان «ملوّن» و«عصري» تُضاف بأيّام الخطّة (~/release_work/design_v4/PLAN.md). لا تفعل شيئاً إن لم تتغيّر القيمة.
  static bool setStyle(AppStyle s) {
    if (_style == s) return false;
    _style = s;
    return true;
  }

  static AppStyle get style => _style;

  /// رموز نمطٍ آخر دون تبديله (مصغّرات «نمط التصميم» بالإعدادات — ١ ديسمبر): يُضبط النمط لحظة [read] ثمّ يُعاد. متزامنٌ كلّه، فلا
  /// يرى شيءٌ آخر النمط المؤقّت؛ والفاتح/الداكن كما هو الآن.
  static T peek<T>(AppStyle s, T Function() read) {
    final was = _style;
    _style = s;
    try {
      return read();
    } finally {
      _style = was;
    }
  }

  // ══════════════════ لوحات الأنماط (V4 — اليوم ٢، ٣٠ نوفمبر) ══════════════════
  // «زجاجي» (بدل «ملوّن» — المالك: «الغي النمط الملون مو حلو … بدله سويه بنمط زجاجي»): الصفحة شفّافةٌ فوق خلفيّة «شفق» ناعمة
  // ([LookBackdrop])، والكرت ([card]) أبيض شفّاف بحافّةٍ بيضاء، والنوافذ والأوراق ([surface]/[surfaceSheet]) معتمة للقراءة، و[bgSolid]
  // لما يحجب ما خلفه. «مودرن»: رماديّاتٌ باردة محايدة، نصٌّ أقرب للأسود، وحدودٌ خفيفة جدّاً — والعلامة وألوان الحالة كالأساسي.
  // أدوات الزجاج: ~/release_work/design_v4/tools/glass.py (النصّ فوق الكرت فوق أسوأ بقعة ≥ عتباته). كلاسيك لا خريطة له: كلّ getter مشمول يعيد تعبيره الأصليّ حرفاً.
  // كلّ زوجٍ مفحوصٌ بعتبات test/palette_contrast_test.dart للأنماط الثلاثة × الوضعين (أداة التصميم: ~/release_work/design_v4/tools/palettes.py).
  static const Map<_T, Color> _glassLight = {_T.appBar: Color(0x9EF2F6F9), _T.bg: Color(0x00F2F6F9), _T.bgSolid: Color(0xFFF2F6F9), _T.border: Color(0xD9FFFFFF), _T.borderSoft: Color(0xB3FFFFFF), _T.borderStrong: Color(0x330B1220), _T.card: Color(0xE6FFFFFF), _T.divider: Color(0x120B1220), _T.dividerStrong: Color(0x170B1220), _T.grabber: Color(0x330B1220), _T.pageSurface: Color(0x00F2F6F9), _T.surface: Color(0xFFFFFFFF), _T.surfaceDisabled: Color(0x140B1220), _T.surfaceInput: Color(0x0B0B1220), _T.surfaceSheet: Color(0xFFF6F9FC), _T.textBody: Color(0xFF273142), _T.textHi: Color(0xFF0B1220), _T.textHint: Color(0xFF737E91), _T.textLabel: Color(0xFF667184), _T.textLow: Color(0xFF6C778A), _T.textMid: Color(0xFF4A5567), _T.textPlaceholder: Color(0xFFA3ACBA)};
  static const Map<_T, Color> _glassDark = {_T.appBar: Color(0x9E0A101C), _T.bg: Color(0x000A101C), _T.bgSolid: Color(0xFF0A101C), _T.border: Color(0x26FFFFFF), _T.borderSoft: Color(0x1FFFFFFF), _T.borderStrong: Color(0x3DFFFFFF), _T.card: Color(0xEB161E2C), _T.divider: Color(0x14FFFFFF), _T.dividerStrong: Color(0x1AFFFFFF), _T.grabber: Color(0x40FFFFFF), _T.pageSurface: Color(0x000A101C), _T.surface: Color(0xFF1A2232), _T.surfaceDisabled: Color(0x0DFFFFFF), _T.surfaceInput: Color(0x12FFFFFF), _T.surfaceSheet: Color(0xFF242E41), _T.textBody: Color(0xFFCED7E3), _T.textHi: Color(0xFFF1F5FA), _T.textHint: Color(0xFF7D899B), _T.textLabel: Color(0xFF97A3B5), _T.textLow: Color(0xFF8A96A8), _T.textMid: Color(0xFFB2BDCC), _T.textPlaceholder: Color(0xFF566175)};
  static const Map<_T, Color> _modernLight = {_T.anomalySoftBg: Color(0xFFF0EBFB), _T.bg: Color(0xFFF3F4F6), _T.border: Color(0xFFE6E8EC), _T.borderSoft: Color(0xFFE4E6EA), _T.borderStrong: Color(0xFFD0D4DA), _T.brandSoftBg: Color(0xFFE9F3EE), _T.channelAppSoftBg: Color(0xFFF0EBFB), _T.channelTelegramSoftBg: Color(0xFFE3F1FA), _T.channelWhatsAppSoftBg: Color(0xFFE5F7EB), _T.dangerSoftBg: Color(0xFFFCEAE8), _T.divider: Color(0xFFEFF0F3), _T.dividerStrong: Color(0xFFEBEDF0), _T.grabber: Color(0xFFD7DADF), _T.infoSoftBg: Color(0xFFE8EEFA), _T.successSoftBg: Color(0xFFE5F4EC), _T.surface: Color(0xFFFFFFFF), _T.surfaceDisabled: Color(0xFFECEEF1), _T.surfaceInput: Color(0xFFF3F4F7), _T.surfaceSheet: Color(0xFFFCFCFD), _T.textBody: Color(0xFF353A42), _T.textHi: Color(0xFF0A0C0F), _T.textHint: Color(0xFF9097A0), _T.textLabel: Color(0xFF848B95), _T.textLow: Color(0xFF8A919A), _T.textMid: Color(0xFF5E6570), _T.textPlaceholder: Color(0xFFC3C7CD), _T.warningSoftBg: Color(0xFFF9EFDC)};
  static const Map<_T, Color> _modernDark = {_T.anomalySoftBg: Color(0xFF352548), _T.bg: Color(0xFF09090B), _T.border: Color(0xFF35383E), _T.borderSoft: Color(0xFF313338), _T.borderStrong: Color(0xFF4A4E56), _T.brandSoftBg: Color(0xFF15302A), _T.channelAppSoftBg: Color(0xFF2A2045), _T.channelTelegramSoftBg: Color(0xFF172B40), _T.channelWhatsAppSoftBg: Color(0xFF183026), _T.dangerSoftBg: Color(0xFF402624), _T.divider: Color(0xFF2F3136), _T.dividerStrong: Color(0xFF33353A), _T.grabber: Color(0xFF4A4E56), _T.infoSoftBg: Color(0xFF222D3B), _T.successSoftBg: Color(0xFF1A332B), _T.surface: Color(0xFF1B1C20), _T.surfaceDisabled: Color(0xFF26282D), _T.surfaceInput: Color(0xFF2E3035), _T.surfaceSheet: Color(0xFF24262A), _T.textBody: Color(0xFFCDD1D8), _T.textHi: Color(0xFFF3F4F6), _T.textHint: Color(0xFF7C828B), _T.textLabel: Color(0xFF959BA5), _T.textLow: Color(0xFF8A9099), _T.textMid: Color(0xFFA5ABB4), _T.textPlaceholder: Color(0xFF4E535B), _T.warningSoftBg: Color(0xFF372C14)};

  /// قيمة النمط المختار لهذا الرمز، أو null (كلاسيك، أو رمزٌ لا يغيّره النمط) ⇒ التعبير الأصليّ.
  static Color? _o(_T t) => switch (_style) {
        AppStyle.classic => null,
        AppStyle.glass => (_isDark ? _glassDark : _glassLight)[t],
        AppStyle.modern => (_isDark ? _modernDark : _modernLight)[t],
      };

  // ── «كل الشركات»: لون الشركة بترتيبها في الحساب (color_index) — كالويب ولوحة حسابي حرفاً (server/accountOverview.js
  // PALETTE/PALETTE_DARK، client-v2 lib/account-board.ts)، فالشركة نفسها بلونها نفسه على الهاتف والويب.
  static const List<Color> _companyLight = [
    Color(0xFF2A78D6), Color(0xFFEB6834), Color(0xFF1BAF7A), Color(0xFFEDA100),
    Color(0xFFE87BA4), Color(0xFF008300), Color(0xFF6250D6), Color(0xFFE34948),
  ];
  static const List<Color> _companyDark = [
    Color(0xFF3987E5), Color(0xFFD95926), Color(0xFF199E70), Color(0xFFC98500),
    Color(0xFFD55181), Color(0xFF008300), Color(0xFF9085E9), Color(0xFFE66767),
  ];

  static Color company(int colorIndex) {
    final pal = _isDark ? _companyDark : _companyLight;
    return pal[(colorIndex < 0 ? 0 : colorIndex) % pal.length];
  }

  // ══════════════════ البراند ══════════════════
  // fill الداكن يذوب في الخلفيّة الداكنة (1.41:1) فيُرفع في dark إلى
  // #1E7A5B — أبيض عليه 5.26:1 وفصله عن السطح 3.26:1.
  static const Color _lightBrand = Color(0xFF103D2E);
  static const Color _darkBrand = Color(0xFF23855F);
  static Color get brand => _o(_T.brand) ?? (_isDark ? _darkBrand : _lightBrand);

  /// سطح البطاقة الداكنة الكبيرة — بطاقة الهويّة وبطاقة الباقة وبطاقة
  /// كشف الحساب وبانر النتيجة الداكن.
  ///
  /// ⚠️ **ثابت في الوضعين عمداً**، ولهذا وُجد أصلاً: `brand` يخدم دورين
  /// متعارضين. كتعبئة زرّ يجب أن **يفتح** في الوضع الداكن ليبرز عن السطح
  /// (#103D2E عليه 1.41:1 — يذوب)، وكسطح بطاقة كبيرة يجب أن **يبقى
  /// داكناً** لأنّ كلّ طبقات `onBrand*` معايرة عليه. القياس يحسم:
  /// الأبيض على #103D2E = 12.15:1 وعلى #1E7A5B = 5.26:1، و
  /// `onBrandSecondary` ينزل من 5.41 إلى 2.95 (دون 3:1). فصل الدورين
  /// يعيد البطاقة إلى معايرتها ويُبقي الزرّ بارزاً.
  static const Color brandSurface = Color(0xFF103D2E);

  static const Color _lightBrandDark = Color(0xFF0C2E23);
  static const Color _darkBrandDark = Color(0xFF14563F);
  static Color get brandDark => _o(_T.brandDark) ?? (_isDark ? _darkBrandDark : _lightBrandDark);

  /// Brand Accent — الدور تغيّر: لم يعد «أخضر أفتح للزينة» بل لون
  /// الأيقونات والروابط وقيم النجاح وأزرار المال الإيجابيّة.
  static const Color _lightBrandAccent = Color(0xFF16624A);
  static const Color _darkBrandAccent = Color(0xFF5BC494);
  static Color get brandLight => _o(_T.brandLight) ?? (_isDark ? _darkBrandAccent : _lightBrandAccent);
  static Color get brandAccent => brandLight;

  /// خطّ الرسوم ذات السلسلة الواحدة (إيرادات الثلاثين يوماً، أشرطة التوزيع) — مقيسٌ بمدقّق مهارة
  /// الرسوم (٢٣ أكتوبر): نطاق السطوع وحدّ التشبّع والتباين مع السطح ≥ ٣:١ في الوضعين.
  /// `brandAccent` الفاتح (#16624A) يسقط في حدّ التشبّع فيبدو رماديّاً كخطّ.
  static const Color _lightChartLine = Color(0xFF23855F);
  static const Color _darkChartLine = Color(0xFF3FA97B);
  static Color get chartLine => _o(_T.chartLine) ?? (_isDark ? _darkChartLine : _lightChartLine);

  /// طبقات البراند الناعمة — أيقونة رأس الـsheet 40×40، حبّة «متصل»،
  /// زرّ الفرز النشط، الشريحة المختارة الفاتحة.
  static Color get brandSoftBg =>
      _o(_T.brandSoftBg) ?? (_isDark ? const Color(0xFF16302A) : const Color(0xFFEAF2EE));
  static Color get brandSoftBorder =>
      _o(_T.brandSoftBorder) ?? (_isDark ? const Color(0xFF22483C) : const Color(0xFFCDDFD6));
  static Color get brandOnSoft =>
      _o(_T.brandOnSoft) ?? (_isDark ? const Color(0xFF7FD9AE) : const Color(0xFF103D2E));

  // ══════════════════ النجاح ══════════════════
  // النجاح يتداخل عمداً مع brandAccent — الأخضر نفسه.
  static Color get success =>
      _o(_T.success) ?? (_isDark ? const Color(0xFF3FB37F) : const Color(0xFF16624A));
  static Color get successFill =>
      _o(_T.successFill) ?? (_isDark ? const Color(0xFF1E7A5B) : const Color(0xFF16624A));

  /// ⚠️ عُمّقت 2026-08-30: #F2F7F4 كانت بتباين 1.08 عن الأبيض — أي
  /// شبه بيضاء، فبدا مربّع الحالة «غير ملوّن» بينما نظائره ملوّنة.
  static Color get successSoftBg =>
      _o(_T.successSoftBg) ?? (_isDark ? const Color(0xFF1E342E) : const Color(0xFFE6F4EC));
  static Color get successSoftBorder =>
      _o(_T.successSoftBorder) ?? (_isDark ? const Color(0xFF22483C) : const Color(0xFFDFEBE5));

  /// النقطة الحيّة 6×6 داخل حبّة «متصل منذ…».
  static Color get successDot =>
      _o(_T.successDot) ?? (_isDark ? const Color(0xFF4FD69B) : const Color(0xFF2E9E6B));

  // ══════════════════ التحذير ══════════════════
  // ذهبي داكن لا أصفر مشرق. `warningFill` **تعبئةٌ** ثابتة بالوضعين: أبيض عليها 5.02:1 وفصلها عن السطح الداكن 3.42:1.
  // ⛔ ليست لون نصٍّ ولا رقمٍ ولا أيقونة: بالداكن 3.1:1 على الكرت و2.6:1 على خلفيّتها الخفيفة، فتبهت ⇒ `warning` (بالفاتح هما واحد).
  static Color get warning =>
      _o(_T.warning) ?? (_isDark ? const Color(0xFFE0B457) : const Color(0xFF97650B));
  static const Color warningFill = Color(0xFF97650B);
  static Color get warningSoftBg =>
      _o(_T.warningSoftBg) ?? (_isDark ? const Color(0xFF3A2F16) : const Color(0xFFF8EFDD));
  static Color get warningSoftBorder =>
      _o(_T.warningSoftBorder) ?? (_isDark ? const Color(0xFF4D3D18) : const Color(0xFFF0E1C4));
  static Color get warningOnSoft =>
      _o(_T.warningOnSoft) ?? (_isDark ? const Color(0xFFE0B457) : const Color(0xFF7A5A0C));

  // ══════════════════ الخطر ══════════════════
  // أعمق وأدفأ من #DC2626 السابق.
  static const Color _lightError = Color(0xFFB02A22);
  static const Color _darkError = Color(0xFFF0837A);
  static Color get error => _o(_T.error) ?? (_isDark ? _darkError : _lightError);

  /// تعبئة زرّ الخطر — تختلف عن `error` في الوضع الداكن لأنّ النصّ
  /// الفاتح يحتاج تعبئة أغمق (#C8382F: أبيض 5.17:1).
  static Color get errorFill =>
      _o(_T.errorFill) ?? (_isDark ? const Color(0xFFC8382F) : const Color(0xFFB02A22));
  static Color get dangerSoftBg =>
      _o(_T.dangerSoftBg) ?? (_isDark ? const Color(0xFF442927) : const Color(0xFFFBEBE9));
  static Color get dangerSoftBorder =>
      _o(_T.dangerSoftBorder) ?? (_isDark ? const Color(0xFF4E2B27) : const Color(0xFFF6DDDA));

  /// نصّ صغير داخل البانر الأحمر — أغمق من الـfill عمداً (7.45:1).
  static Color get dangerOnSoft =>
      _o(_T.dangerOnSoft) ?? (_isDark ? const Color(0xFFF0837A) : const Color(0xFF8E2E27));

  /// حدّ الكارت الأبيض ذي الدلالة الخطرة (كارت الدين، زرّ الحذف الشبحي).
  static Color get dangerBorderCard =>
      _o(_T.dangerBorderCard) ?? (_isDark ? const Color(0xFF43302D) : const Color(0xFFF0DEDC));

  // ══════════════════ الأسطح ══════════════════
  // سلّم رباعي: خلفيّة الشاشة → سطح الكارت → سطح الـsheet → سطح غاطس.
  static const Color _lightBg = Color(0xFFF4F5F2);
  static const Color _darkBg = Color(0xFF0E1512);
  static Color get bg => _o(_T.bg) ?? (_isDark ? _darkBg : _lightBg);

  /// لونٌ معتم لما يحجب ما خلفه (رأسٌ مثبّت فوق قائمة، حلقةٌ تقطع الصفحة) — في «زجاجي» الصفحة شفّافة ([bg]) فيلزم لونٌ معتم؛
  /// وفي الأنماط الأخرى هو [bg] نفسه حرفاً.
  static Color get bgSolid => _o(_T.bgSolid) ?? bg;

  static const Color _lightSurface = Color(0xFFFFFFFF);
  static const Color _darkSurface = Color(0xFF1E2522);
  static Color get surface => _o(_T.surface) ?? (_isDark ? _darkSurface : _lightSurface);

  /// سطح الكرت — في «زجاجي» أبيضٌ شفّاف فوق خلفيّة الشفق (الكرت لا النافذة: النوافذ والأوراق تبقى على [surface] المعتم)؛ وفي
  /// الأنماط الأخرى هو [surface] نفسه حرفاً. تنتقل إليه الكروت شاشةً شاشة بأيّام الخطّة.
  static Color get card => _o(_T.card) ?? surface;

  /// الشريط العلويّ (AppBar) للصفحات — في «زجاجي» زجاجٌ شفّاف فوق الشفق (المحتوى تحته لا خلفه فلا يلزم طمس)؛ وفي غيره [surface]
  /// نفسه حرفاً. (المالك ١ ديسمبر: «تمام كمل التصاميم البقية» — كانت أشرطة الصفحات بيضاء صلبة فوق الزجاج.)
  static Color get appBar => _o(_T.appBar) ?? surface;

  /// صفحةٌ أرضيّتها بيضاء (Scaffold) — في «زجاجي» شفّافة فيظهر الشفق؛ وفي غيره [surface] نفسه حرفاً.
  static Color get pageSurface => _o(_T.pageSurface) ?? surface;

  /// سطح الـbottom sheet — أفتح من الشاشة وأدفأ من الأبيض.
  static Color get surfaceSheet =>
      _o(_T.surfaceSheet) ?? (_isDark ? const Color(0xFF29302D) : const Color(0xFFFBFBF9));

  /// السطح الغاطس داخل الكارت — بلاطات تحميل/رفع/IP والإشارة/SNR/CCQ.
  /// هو نفسه `surfaceInput` (الاسم القديم محفوظ، 93 استدعاء).
  static const Color _lightSunken = Color(0xFFF7F8F5);
  static const Color _darkSunken = Color(0xFF323936);
  static Color get surfaceInput => _o(_T.surfaceInput) ?? (_isDark ? _darkSunken : _lightSunken);
  static Color get surfaceSunken => surfaceInput;

  /// خلفيّة العنصر المعطّل بالكامل.
  static Color get surfaceDisabled =>
      _o(_T.surfaceDisabled) ?? (_isDark ? const Color(0xFF2A312E) : const Color(0xFFEFF1ED));

  // ══════════════════ الحدود والفواصل ══════════════════
  // أربع رتب مفصولة بالدور — اللوحة السابقة كان فيها اثنتان.
  static const Color _lightBorder = Color(0xFFE7E9E5);
  static const Color _darkBorder = Color(0xFF39403D);
  static Color get border => _o(_T.border) ?? (_isDark ? _darkBorder : _lightBorder);

  /// حدّ الحبّات والعناصر القابلة للاختيار (غير المختارة) — V4، ٢ ديسمبر. «زجاجي» الفاتح حدّه العامّ أبيض (حافّة الزجاج على الشفق)
  /// فتختفي الحبّة البيضاء داخل كرتٍ أو ورقةٍ بيضاء (حبّات «رتّب حسب» في «تقارير البوّابة»): حدٌّ داكنٌ خفيف يُرى على الشفق والكرت
  /// والورقة معاً. غيره = [border] حرفاً (الأساسي والمودرن والزجاجي الداكن بلا تغيير).
  static Color get controlBorder => _style == AppStyle.glass && !_isDark ? const Color(0x240B1220) : border;

  static const Color _lightBorderStrong = Color(0xFFCDD2CC);
  static const Color _darkBorderStrong = Color(0xFF4E5552);
  static Color get borderStrong =>
      _o(_T.borderStrong) ?? (_isDark ? _darkBorderStrong : _lightBorderStrong);

  /// فاصل شعري بين صفوف المعلومات داخل الكارت الواحد.
  static Color get divider =>
      _o(_T.divider) ?? (_isDark ? const Color(0xFF303734) : const Color(0xFFF0F1EE));

  /// فاصل بنيوي — رأس الـsheet عن جسمه، وجسمه عن شريط الأزرار.
  static Color get dividerStrong =>
      _o(_T.dividerStrong) ?? (_isDark ? const Color(0xFF353C39) : const Color(0xFFEFF1ED));

  /// حدّ العناصر التفاعليّة الفاتحة (شريط البحث، الشريحة غير المختارة).
  static Color get borderSoft =>
      _o(_T.borderSoft) ?? (_isDark ? const Color(0xFF333A37) : const Color(0xFFE4E7E2));

  /// مقبض السحب في الـsheet (42×4) والنقطة الفاصلة بين الباقة والسعر.
  static Color get grabber =>
      _o(_T.grabber) ?? (_isDark ? const Color(0xFF4E5552) : const Color(0xFFDCE0DA));

  // ══════════════════ النصوص ══════════════════
  // اللوحة السابقة كانت ثلاث درجات؛ المخطّط يحتاج ستّاً. الأسماء
  // القديمة الثلاثة محفوظة وأُضيفت ثلاث حولها.
  static const Color _lightTextHi = Color(0xFF121614);
  static const Color _darkTextHi = Color(0xFFF0F3F0);
  static Color get textHi => _o(_T.textHi) ?? (_isDark ? _darkTextHi : _lightTextHi);

  /// نصّ الجسم — أثقل من `textMid`: تسميات بلاطات الإجراءات، نصّ
  /// الشريحة غير المختارة، نصّ الـcheckbox. (9.72:1 على أبيض)
  static Color get textBody =>
      _o(_T.textBody) ?? (_isDark ? const Color(0xFFCBD3CE) : const Color(0xFF3E4642));

  // #6E766F رسب بـ4.28:1 على `bg` (المطلوب 4.5). عُتّم بأربع درجات
  // فحافظ على الـhue وبلغ 4.60. **هذه الرتبة تبقى معتّمة** — إنّها
  // آخر رتبة تحمل معلومة تُقرأ، فتخضع لـAA بلا تفاوض.
  static const Color _lightTextMid = Color(0xFF69716A);
  static const Color _darkTextMid = Color(0xFFA9B3AD);
  static Color get textMid => _o(_T.textMid) ?? (_isDark ? _darkTextMid : _lightTextMid);

  /// تسمية الحقل — «طريقة الدفع»، «الدين الحالي»، الجهة اليمنى من
  /// صفوف المعلومات. مقصود أن يكون خافتاً؛ لا تستعمله لنصّ يُقرأ طويلاً.
  /// ⚠️ 2026-08-30: أُعيدت إلى قيمة المخطّط بعد ملاحظة المستخدم أنّ
  /// الواجهة «صارت غامقة». التعتيم السابق (#7A827C) كان لبلوغ 3:1 على
  /// `bg`، وكلفته أنّ كلّ تسمية وعدّاد وتاريخ ثانوي صار أثقل بصريّاً
  /// بنحو 40%. راجع رأس `palette_contrast_test.dart` للمقايضة كاملةً.
  static Color get textLabel =>
      _o(_T.textLabel) ?? (_isDark ? const Color(0xFF9BA5A0) : const Color(0xFF8A928C));

  static const Color _lightTextLow = Color(0xFF909892);
  static const Color _darkTextLow = Color(0xFF8B958F);
  static Color get textLow => _o(_T.textLow) ?? (_isDark ? _darkTextLow : _lightTextLow);

  /// أيقونات الحقول الساكنة ونصوص المساعدة الصغرى.
  static Color get textHint =>
      _o(_T.textHint) ?? (_isDark ? const Color(0xFF7C867F) : const Color(0xFF969D97));

  /// نصّ الحقل الفارغ فقط.
  static Color get textPlaceholder =>
      _o(_T.textPlaceholder) ?? (_isDark ? const Color(0xFF5C6660) : const Color(0xFFC5CAC4));

  // ══════════════════ فوق البراند (on-brand) ══════════════════
  // طبقات ثابتة في الوضعين — سطحها داكن أصلاً. لذلك بطاقة الهويّة
  // وبطاقة كشف الحساب وبطاقة التجديد لا تحتاج أيّ تعديل في dark mode.
  static const Color onBrand = Color(0xFFFFFFFF);

  /// كلّ الرتب أدناه معايرة على `brandSurface` (#103D2E) لا على `brand`،
  /// ولذلك تصحّ كـ`const`: سطحها ثابت في الوضعين. القياسات فوقه:
  /// الأبيض 12.15 · fill1 9.34 · fill2 7.99 · secondary 5.41 · tertiary 4.27.
  static const Color onBrandSecondary = Color(0x99FFFFFF); // .60
  static const Color onBrandTertiary = Color(0x80FFFFFF); // .50
  static const Color onBrandStrong = Color(0xCCFFFFFF); // .80
  static const Color onBrandFill1 = Color(0x17FFFFFF); // .09 — سطح مرتفع
  static const Color onBrandFill2 = Color(0x24FFFFFF); // .14 — حبّة/فاصل
  static const Color onBrandFill3 = Color(0x29FFFFFF); // .16 — فاصل أدقّ
  static const Color onBrandMint = Color(0xFF6EE7A8); // نقطة حيّة + واتساب
  static const Color onBrandDanger = Color(0xFFFFC9C3); // قيمة الدين
  static const Color onBrandWarn = Color(0xFFF2CF7E); // نقطة تنبيهٍ هادئة (إشعارات تطبيق المشترك متوقّفة) — 7.9:1 على brandSurface

  /// ورق الوصل في معاينة «تصميم الوصل» — أبيض في الوضعين: صورة ما يخرج من الطابعة لا سطحٌ من الواجهة.
  static const Color paper = Color(0xFFFFFFFF);

  // ══════════════════ الطبقة المعتّمة ══════════════════
  // مبنيّة على #121614 لا على أسود صافٍ — `Colors.black.withOpacity`
  // لن تطابقها. على الداكن تُرفع إلى .62 وإلّا ضاع الفصل.
  static Color get scrim =>
      _isDark ? const Color(0x9E121614) : const Color(0x6B121614);

  /// اللون **الوحيد خارج عائلات اللوحة** — محجوز لحالة واحدة بعينها:
  /// مشترك **منتهي لكنّه لا يزال متصلاً**. هذه حالة شاذّة منطقيّاً
  /// (اشتراكه انتهى والشبكة لم تفصله) وليست درجة من درجات النجاح أو
  /// التحذير أو الخطر، فلا تصحّ في أي عائلة.
  ///
  /// أُعيد بعد بلاغ 2026-08-29: توحيد الألوان الأوّلي ابتلعه في
  /// `brandAccent` فضاعت الحالة من رمز الحالة في القائمة.
  /// القيمتان مُختارتان بقياس ΔE76 لا بالذوق: يجب أن تفترق عن `info`
  /// و`warning` — الحالتين الأخريين اللتين تشاركانها **نفس الأيقونة**
  /// (wifi)، فاللون هو القناة الوحيدة بينها. القياس:
  /// نهاراً ΔE↔info 57.8 و↔warning 128.0 · ليلاً 60.3 و120.3.
  /// (المحاولة الأولى #B79BF5 رسبت بـΔE=19 عن `info` الليلي.)
  static Color get anomaly =>
      _o(_T.anomaly) ?? (_isDark ? const Color(0xFFC86BF5) : const Color(0xFF5B21B6));
  static Color get anomalySoftBg =>
      _o(_T.anomalySoftBg) ?? (_isDark ? const Color(0xFF3A284E) : const Color(0xFFF1ECFB));

  // ══════════════════ قنوات الإرسال ══════════════════
  // علامات طرف ثالث: اللون **ثابت في الوضعين** لأنّ المستخدم يتعرّف
  // على القناة منه — تغييره ليلاً يكسر التعرّف. الخلفيّة وحدها تتبع
  // الوضع لتبقى مرئيّة على السطح.
  static const Color channelWhatsApp = Color(0xFF25D366);
  static Color get channelWhatsAppSoftBg =>
      _o(_T.channelWhatsAppSoftBg) ?? (_isDark ? const Color(0xFF1B3126) : const Color(0xFFE6F7EC));
  static const Color channelTelegram = Color(0xFF229ED9);
  static Color get channelTelegramSoftBg =>
      _o(_T.channelTelegramSoftBg) ?? (_isDark ? const Color(0xFF182D42) : const Color(0xFFE4F2FA));
  /// تطبيق MyServices للمشترك (١٨ نوفمبر — قناة التبليغات الثالثة): بنفسجيٌّ يميّزها عن أخضر الواتساب وأزرق تلغرام، ثابتٌ في الوضعين.
  static const Color channelApp = Color(0xFF7C3AED);
  static Color get channelAppSoftBg =>
      _o(_T.channelAppSoftBg) ?? (_isDark ? const Color(0xFF2C2147) : const Color(0xFFF1ECFB));

  /// اللون الأزرق الوحيد في المخطّط (قيمة «رفع» فقط) — بلا عائلة.
  static Color get info =>
      _o(_T.info) ?? (_isDark ? const Color(0xFF8FAEE8) : const Color(0xFF3F5C99));

  /// خلفيّة `info` الناعمة. لم تكن موجودة، فكان مربّع حالة «متصل»
  /// يستعمل `brandSoftBg` الخضراء تحت أيقونة زرقاء — تناقض لاحظه
  /// المستخدم فوراً: «المتصل ملوّن فقط إشارة الواي فاي لا المربّع».
  static Color get infoSoftBg =>
      _o(_T.infoSoftBg) ?? (_isDark ? const Color(0xFF26313D) : const Color(0xFFE8EEF9));
  static Color get infoSoftBorder =>
      _o(_T.infoSoftBorder) ?? (_isDark ? const Color(0xFF2B3A4E) : const Color(0xFFCFDCF0));
}

/// النغمة الدلاليّة — رباعيّة `fill · softBg · softBorder · onSoft`
/// تُمرَّر ككيان واحد بدل تمرير `Color` مفرد.
///
/// لماذا: النمط الغالب في التطبيق كان تمرير لون واحد ثمّ اشتقاق
/// خلفيّته بـ`color.withValues(alpha: .1)` وحدّه بـ`.3`. هذا **ينهار
/// ليلاً** لسببين: الاشتقاق بالشفافيّة لا يورث وعي الوضع، وبعض التوكنات
/// تنقلب اتّجاهاً (`error` يفتح من #B02A22 إلى #F0837A فتصير خلفيّته
/// الشفّافة ضباباً وردياً بدل عتمة حمراء).
///
/// تمرير `AppTone` بدل `Color` يجعل الأربعة تأتي من اللوحة معاً، فتصحّ
/// في الوضعين بلا اشتقاق.
enum AppTone {
  brand,
  success,
  warning,
  danger,
  info,

  /// الحالة الشاذّة: «منتهي لكنّه متصل» — لا تنتمي لأي عائلة.
  anomaly,

  /// قناتا الإرسال. لونهما **علامة طرف ثالث** لا حالة: يبقى ثابتاً في
  /// الوضعين لأنّ المستخدم يتعرّف على القناة منه. خلفيّتاهما وحدهما
  /// تتبعان الوضع.
  whatsapp,
  telegram,
  neutral;

  /// لون الأيقونة والرقم والنصّ (والرسوم: خطّ، شريط، نقطة). ما فوقه نصّ أبيض ⇒ [solid].
  Color get fill => switch (this) {
        AppTone.brand => AppColors.brandAccent,
        AppTone.success => AppColors.success,
        AppTone.warning => AppColors.warning,
        AppTone.danger => AppColors.error,
        AppTone.info => AppColors.info,
        AppTone.anomaly => AppColors.anomaly,
        AppTone.whatsapp => AppColors.channelWhatsApp,
        AppTone.telegram => AppColors.channelTelegram,
        AppTone.neutral => AppColors.textMid,
      };

  /// خلفيّةٌ ممتلئة فوقها نصّ أبيض (`onBrand`): زرّ التأكيد والحبّة الممتلئة. الأصفر وحده يفترق عن [fill]: بالداكن [fill] يفتح
  /// ليُقرأ رقماً وأيقونة (#E0B457)، والأبيض فوقه 1.9:1 ⇒ تبقى التعبئة #97650B بالوضعين. والبقيّة [fill] نفسه.
  Color get solid => this == AppTone.warning ? AppColors.warningFill : fill;

  /// خلفيّة الحبّة/المربّع الخفيفة.
  Color get softBg => switch (this) {
        AppTone.brand => AppColors.brandSoftBg,
        AppTone.success => AppColors.successSoftBg,
        AppTone.warning => AppColors.warningSoftBg,
        AppTone.danger => AppColors.dangerSoftBg,
        AppTone.info => AppColors.infoSoftBg,
        AppTone.anomaly => AppColors.anomalySoftBg,
        AppTone.whatsapp => AppColors.channelWhatsAppSoftBg,
        AppTone.telegram => AppColors.channelTelegramSoftBg,
        AppTone.neutral => AppColors.surfaceSunken,
      };

  /// حدّ الحبّة/الكارت الخفيف.
  Color get softBorder => switch (this) {
        AppTone.brand => AppColors.brandSoftBorder,
        AppTone.success => AppColors.successSoftBorder,
        AppTone.warning => AppColors.warningSoftBorder,
        AppTone.danger => AppColors.dangerSoftBorder,
        AppTone.info => AppColors.infoSoftBorder,
        AppTone.anomaly => AppColors.anomalySoftBg,
        AppTone.whatsapp => AppColors.channelWhatsAppSoftBg,
        AppTone.telegram => AppColors.channelTelegramSoftBg,
        AppTone.neutral => AppColors.border,
      };

  /// النصّ فوق `softBg` — أغمق من `fill` ليبلغ 4.5:1.
  Color get onSoft => switch (this) {
        AppTone.brand => AppColors.brandOnSoft,
        AppTone.success => AppColors.brandOnSoft,
        AppTone.warning => AppColors.warningOnSoft,
        AppTone.danger => AppColors.dangerOnSoft,
        AppTone.info => AppColors.info,
        AppTone.anomaly => AppColors.anomaly,
        AppTone.whatsapp => AppColors.channelWhatsApp,
        AppTone.telegram => AppColors.channelTelegram,
        AppTone.neutral => AppColors.textBody,
      };
}
