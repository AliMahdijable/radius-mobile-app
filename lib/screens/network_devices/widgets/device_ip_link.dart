import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/widgets/copyable.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../theme/colors.dart';
import '../device_web_logins.dart';
import '../device_web_screen.dart';
import '../device_web_windows.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// عنوان الجهاز (IP) رابطاً: النقر يفتح واجهة إدارته (`http://IP`) — داخل التطبيق ([DeviceWebScreen]) على أندرويد والآيفون
/// والماك، وبالمتصفح على ويندوز — والضغط المطوّل (أو الزرّ الأيمن) ينسخه كما كان ([Copyable]).
///
/// المالك ٣٠ أكتوبر: «بقسم الاجهزه ضيفلنا ميزه النقر على الايبي الجهاز يفتح كوكل يعني يفتح الرابط بالمتصفح في جميع المنصات»؛
/// ثمّ ٧ ديسمبر: «بقسم الاجهزه نكدر نخلي النقر ع الجهاز ايبيه يفتح صفحه بداخل التطبيق» ⇒ صفحةٌ داخل التطبيق، ثمّ «اي خليه داخل
/// التطبيق هم بجدول المشتركين والكارت» ⇒ عنوان المشترك أيضاً (الجدول هنا، والكارت بـ[openInside]).
/// `http` لا `https`: واجهات الأجهزة (مايكروتك، يوبيكويتي، الأولتات…) تجيب على 80 أو تحوّل بنفسها إلى https.
/// داخل بطاقةٍ تفتح الجهاز بالنقر: النقر على العنوان نفسه يفتح المتصفح، وخارجه يفتح الجهاز كما كان.
class DeviceIpLink extends StatelessWidget {
  const DeviceIpLink(
    this.ip, {
    super.key,
    this.text,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.title,
    this.inApp = true,
    this.logins,
    this.quiet = false,
  });

  /// رابطٌ هادئ (١٥ ديسمبر — صفوف قائمة الأجهزة بالتصميم الثالث): رماديٌّ بخطٍّ خفيف لا أخضر — يُعرف أنّه يُضغط ولا يلوّن كلّ صفّ.
  final bool quiet;

  final String ip;

  /// النصّ المعروض بدل العنوان وحده («العنوان · الطراز» في بطاقة النظرة العامّة).
  final String? text;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;

  /// اسم الجهاز لشريط صفحته داخل التطبيق (غيابه ⇒ العنوان نفسه).
  final String? title;

  /// true (الافتراضيّ): صفحةٌ داخل التطبيق حيث أمكن ([DeviceWebScreen.supported])؛ false: المتصفح الخارجيّ دائماً.
  final bool inApp;

  /// بيانات الدخول المحفوظة التي تُعبّأ في صفحته ([DeviceWebSavedLogins]) — غيابها ⇒ ما دخل به التطبيق على هذا العنوان وحده
  /// ([DeviceWebSavedLogins.ofAddress]).
  final DeviceWebSavedSource? logins;

  /// رابط الجهاز: `http://IP`؛ IPv6 بين قوسين؛ «host:port» كما هو؛ رابطٌ بمخطّطه (http/https) يُترك؛ فارغٌ أو بمسافات ⇒ null.
  static Uri? urlFor(String raw) {
    final v = raw.trim();
    if (v.isEmpty || v == '—' || v == '-' || RegExp(r'\s').hasMatch(v)) return null;
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(v)) {
      final u = Uri.tryParse(v);
      return u != null && u.host.isNotEmpty ? u : null;
    }
    // IPv6 بلا قوسين (أكثر من نقطتين رأسيّتين) ⇒ [..]؛ وإلّا host أو host:port.
    final host = ':'.allMatches(v).length > 1 && !v.startsWith('[') ? '[$v]' : v;
    final u = Uri.tryParse('http://$host');
    return u != null && u.host.isNotEmpty ? u : null;
  }

  /// يفتح الرابط بالمتصفح الخارجيّ — يُستبدل في الاختبار.
  @visibleForTesting
  static Future<bool> Function(Uri url) launcher = (url) => launchUrl(url, mode: LaunchMode.externalApplication);

  /// يفتح واجهة الجهاز؛ تعذّر الفتح ⇒ رسالةٌ قصيرة (لا صمت).
  static Future<void> open(BuildContext context, String ip) async {
    final url = urlFor(ip);
    if (url == null) return;
    var ok = false;
    try {
      ok = await launcher(url);
    } catch (_) {
      ok = false;
    }
    if (!ok && context.mounted) showSheetSnack(context, tl('تعذّر فتح المتصفح على {0}', [ip]), isError: true);
  }

  /// يفتح واجهة الجهاز داخل التطبيق ([DeviceWebScreen]) — فوق كلّ شيء (المسار الجذريّ: لا تكبير الحاسبة ولا شريطها حول
  /// صفحة الويب)؛ منصّةٌ بلا WebView (ويندوز) ⇒ المتصفح ([open]). [logins]: بيانات الدخول التي تُعبّأ فيها (٨ ديسمبر).
  static Future<void> openInside(BuildContext context, String ip, {String? title, DeviceWebSavedSource? logins}) async {
    final url = urlFor(ip);
    if (url == null) return;
    if (!DeviceWebScreen.supported) return open(context, ip);
    // ويندوز بلا Edge المدمج (WebView2) ⇒ المتصفّح الخارجيّ كما كان
    if (DeviceWebScreen.checkWindowsRuntime && !await WindowsWeb.available()) {
      if (context.mounted) return open(context, ip);
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      builder: (_) => DeviceWebScreen(
        url: url,
        ip: ip.trim(),
        title: title,
        logins: logins ?? DeviceWebSavedLogins.ofAddress(ip.trim()),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final url = urlFor(ip);
    final base = style ?? DefaultTextStyle.of(context).style;
    final label = Text(
      text ?? ip,
      maxLines: maxLines,
      overflow: overflow,
      textDirection: text == null ? TextDirection.ltr : null,
      style: url == null
          ? base
          : base.copyWith(
              color: quiet ? AppColors.textMid : AppColors.brandAccent,
              decoration: TextDecoration.underline,
              decorationColor: quiet ? AppColors.textLow.withValues(alpha: 0.5) : AppColors.brandAccent.withValues(alpha: 0.45),
            ),
    );
    if (url == null) return label;
    final inside = inApp && DeviceWebScreen.supported;
    return Copyable(
      label: 'IP',
      value: ip,
      child: Semantics(
        link: true,
        label: inside ? tl('افتح صفحة {0}', [ip]) : tl('افتح {0} بالمتصفح', [ip]),
        child: Tooltip(
          message: inside ? tl('فتح صفحة الجهاز') : tl('فتح بالمتصفح'),
          waitDuration: const Duration(milliseconds: 600),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => inApp ? openInside(context, ip, title: title, logins: logins) : open(context, ip),
              child: label,
            ),
          ),
        ),
      ),
    );
  }
}
