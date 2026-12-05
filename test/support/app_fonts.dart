import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// يُحمّل خطّ التطبيق الحقيقيّ داخل الاختبار.
///
/// ── لماذا هذا ضروريّ ──────────────────────────────────────────────
/// `flutter test` يستبدل افتراضيّاً خطّاً احتياطيّاً كلّ محرفٍ فيه بعرض
/// حجم الخطّ تماماً. قِيس: «تسديد دين قبل 22 س» ١٨ محرفاً × ١٢٫٥ =
/// ٢٢٥٫٥ نقطة بالضبط — رقمٌ لا علاقة له بالواقع.
///
/// فأيّ اختبارٍ يسأل «هل يتّسع النصّ؟» بلا الخطّ الحقيقيّ يقيس الخطّ
/// الاحتياطيّ: يُنذر كذباً على تصميمٍ سليم، ويصمت عن ضيقٍ حقيقيّ.
///
/// ⚠️ وIBM Plex Sans Arabic **مرفقٌ في المستودع** لا يُجلب من الشبكة
/// (`assets/fonts/`) — فتحميلُه في الاختبار ممكنٌ وحتميّ النتيجة.
Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final loader = FontLoader('IBMPlexSansArabic');
  for (final w in const ['400', '500', '600', '700']) {
    loader.addFont(
      rootBundle.load('assets/fonts/IBMPlexSansArabic-$w.ttf'),
    );
  }
  await loader.load();
  // شعارا القنوات (ChannelIcons — ٦ ديسمبر): خطّ أيقونات التطبيق نفسه — بلاه يُرسمان مربّعين باللقطات
  final glyphs = FontLoader('ChannelGlyphs')..addFont(rootBundle.load('assets/fonts/channel_glyphs.ttf'));
  await glyphs.load();
}

/// خطوط «الخطّ» الخمسة الأخرى (تصميم V4، ٣٠ نوفمبر) فوق خطّ التطبيق — لاختبارات التبديل ولقطاته وحدها؛ بقيّة الاختبارات لا تحتاجها
/// (الافتراضي IBM Plex). الأسماء كما في pubspec وAppFont.
Future<void> loadAllAppFonts() async {
  await loadAppFonts();
  for (final family in const ['Cairo', 'Tajawal', 'Almarai', 'NotoKufiArabic', 'Alexandria']) {
    final loader = FontLoader(family);
    for (final w in const ['500', '600', '700']) {
      loader.addFont(rootBundle.load('assets/fonts/$family-$w.ttf'));
    }
    await loader.load();
  }
}
