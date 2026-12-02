import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show LiquidGlassWidgets;

import 'look.dart';

/// «الخطّ» و«نمط التصميم» — تصميم V4 (المالك ٣٠ نوفمبر ٢٠٢٦: «أريد نخلي صلاحية إنه يقدر يغير الخط مال التطبيق، أكثر من نوع من خط
/// مسنودات نضيف له، يقدر يغير نمط تصميم التطبيق … على انه لا يأثر هذا على اي عمليات»؛ والأنماط: «أساسي وزجاجي ومودرن»).
///
/// **شكلٌ وحده**: لا عمليّة ولا حساب ولا طلب للخادم ولا نصّ رسالة يتغيّر. الافتراضي — IBM Plex + كلاسيك — هو التطبيق كما كان
/// بالبكسل (لقطات الاختبار القائمة تمرّ بلا تغيير). يُحفظ على هذا الجهاز كـ«حجم العرض»، والوصل المطبوع يبقى بخطّ IBM Plex دائماً
/// (print_output / receipt_preview يحمّلان ملفّاته مباشرةً).

/// الخطوط الستّة — اختارها المالك من معاينةٍ على الشاشة الحقيقيّة (١ و٢ و٣ و٤ و٥ و٨ من ثمانية). مضمّنة (pubspec) ورخصتها OFL.
enum AppFont {
  ibmPlex('IBMPlexSansArabic'),
  cairo('Cairo'),
  tajawal('Tajawal'),
  almarai('Almarai'),
  notoKufi('NotoKufiArabic'),
  alexandria('Alexandria');

  const AppFont(this.family);

  /// اسم العائلة كما في pubspec.
  final String family;
}

/// الأنماط الثلاثة (المالك ٣٠ نوفمبر: «يصير أساسي وزجاجي ومودرن»؛ ألغى «ملوّن»: «مو حلو، صار مزعج كلش»). classic = «أساسي» = اليوم؛
/// «زجاجي» و«مودرن» يُفتحان حين يكتملان ([AppLookPref.ready]).
enum AppStyle { classic, glass, modern }

class AppLookPref {
  AppLookPref._();

  static const _storage = FlutterSecureStorage(
    // كخزنة المظهر و«حجم العرض»: خطأ قراءةٍ عابر لا يحذف المفتاح.
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _fontKey = 'app.font.v1';
  static const _styleKey = 'app.style.v1';

  static final ValueNotifier<AppFont> font = ValueNotifier<AppFont>(AppFont.ibmPlex);
  static final ValueNotifier<AppStyle> style = ValueNotifier<AppStyle>(AppStyle.classic);

  /// الأنماط المفتوحة للاختيار — الثلاثة (المالك ١ ديسمبر: «تمام كمل التصاميم البقية» بعد «أفتح الأنماط للاختيار؟»).
  static const Set<AppStyle> ready = {AppStyle.classic, AppStyle.glass, AppStyle.modern};

  /// مرّةً قبل runApp — فلا يتبدّل الخطّ بعد أوّل إطار. تعذّر القراءة أو قيمةٌ مجهولة ⇒ الافتراضي (تفضيلٌ لا أكثر).
  static Future<void> load() async {
    try {
      final f = await _storage.read(key: _fontKey);
      font.value = AppFont.values.firstWhere((x) => x.name == f, orElse: () => AppFont.ibmPlex);
    } catch (_) {
      font.value = AppFont.ibmPlex;
    }
    try {
      final s = await _storage.read(key: _styleKey);
      final v = AppStyle.values.firstWhere((x) => x.name == s, orElse: () => AppStyle.classic);
      style.value = ready.contains(v) ? v : AppStyle.classic;
    } catch (_) {
      style.value = AppStyle.classic;
    }
  }

  static Future<void> setFont(AppFont v) async {
    font.value = v;
    try {
      if (v == AppFont.ibmPlex) {
        await _storage.delete(key: _fontKey);
      } else {
        await _storage.write(key: _fontKey, value: v.name);
      }
    } catch (_) {}
  }

  /// نمطٌ غير جاهز لا يُختار (لا شيء يتغيّر).
  static Future<void> setStyle(AppStyle v) async {
    if (!ready.contains(v)) return;
    style.value = v;
    try {
      if (v == AppStyle.classic) {
        await _storage.delete(key: _styleKey);
      } else {
        await _storage.write(key: _styleKey, value: v.name);
      }
    } catch (_) {}
  }

  /// رخص الخطوط في صفحة التراخيص — مرّةً عند الإقلاع.
  static void registerLicenses() {
    LicenseRegistry.addLicense(() async* {
      for (final f in AppFont.values) {
        try {
          final text = await rootBundle.loadString('assets/fonts/licenses/${f.family}-OFL.txt');
          yield LicenseEntryWithLineBreaks(<String>[f.family], text);
        } catch (_) {/* رخصةٌ ناقصة لا تُسقط صفحة التراخيص */}
      }
    });
  }
}

/// يلفّ التطبيق كلّه (في `MaterialApp.builder`، فوق الـNavigator — كلّ صفحةٍ ونافذةٍ وورقةٍ تحته).
///
/// تبديل الخطّ أو النمط يعيد بناء **كلّ** ما تحته في الإطار نفسه — لا ما يعتمد على الثيم وحده — بلا إعادة تشغيل وبلا فقد حالة:
/// الصفحة المفتوحة وما كُتب فيها يبقيان (الاختيار يتمّ من الإعدادات والمدير فيها).
class AppLookScope extends StatefulWidget {
  const AppLookScope({super.key, required this.child});

  final Widget child;

  @override
  State<AppLookScope> createState() => _AppLookScopeState();
}

class _AppLookScopeState extends State<AppLookScope> {
  @override
  void initState() {
    super.initState();
    AppLookPref.font.addListener(_rebuildAll);
    AppLookPref.style.addListener(_rebuildAll);
  }

  @override
  void dispose() {
    AppLookPref.font.removeListener(_rebuildAll);
    AppLookPref.style.removeListener(_rebuildAll);
    super.dispose();
  }

  void _rebuildAll() {
    if (!mounted) return;
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  /// في «زجاجي» تُرسم خلفيّة الشفق تحت التطبيق كلّه أيضاً — لما لا يرسمها انتقاله (صفحات PageRouteBuilder). غيره: [child] حرفاً.
  @override
  // «زجاجي» بمكتبة الزجاج السائل (تجربة ٣ ديسمبر): بلا ثيمٍ ولا قياسٍ تكيّفيّ فلا يتغيّر شجر الأنماط الأخرى؛ تحترم «تقليل
  // الشفافية» و«تقليل الحركة» بالجهاز، وفاتحها/داكنها من ثيم التطبيق.
  Widget build(BuildContext context) => LiquidGlassWidgets.wrap(
        respectSystemAccessibility: true,
        brightnessResolver: Theme.maybeBrightnessOf,
        child: LookBackdrop(child: widget.child),
      );
}
