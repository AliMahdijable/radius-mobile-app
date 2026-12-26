import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../core/platform/app_platform.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_version.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// إجبار تحديث التطبيق (٣ نوفمبر — المالك: «اريد اجبار الكل على النسخه الاخر اصدار»). الخادم (server/appGate.js) يحدّد أقلّ نسخة
/// لكلّ نظام؛ التطبيق يرسل نسخته مع كلّ طلب (x-app-build) ويسأل `/api/app-gate` عند الإقلاع. نسخةٌ أقلّ — أو ردّ
/// `APP_FORCE_UPDATE` من أيّ طلب — ⇒ شاشة «حدّث التطبيق» فوق كلّ شيء، لا تُغلق، وفيها زرّ المتجر.
class UpdateRequired {
  const UpdateRequired({required this.message, required this.storeUrl, this.minBuild});
  final String message;
  final String storeUrl;
  final int? minBuild;
}

/// «تحديث جديد» (٢٥ نوفمبر — المالك: «زر يمثل وجود تحديث للتطبيق… من اكو تحديث جديد الزر يظهر بشكل لامع»): نسخةٌ أحدث متاحة بمتجر
/// هذا النظام وليست مطلوبة — الخادم يقولها بـ`latest` في `/api/app-gate` (يُكتب بعد نشر الإصدار بالمتجر: scripts/app_gate.js latest).
class UpdateAvailable {
  const UpdateAvailable({required this.storeUrl, required this.latestBuild});
  final String storeUrl;
  final int latestBuild;

  @override
  bool operator ==(Object other) => other is UpdateAvailable && other.storeUrl == storeUrl && other.latestBuild == latestBuild;

  @override
  int get hashCode => Object.hash(storeUrl, latestBuild);
}

class UpdateGate {
  UpdateGate._();

  static final ValueNotifier<UpdateRequired?> required = ValueNotifier(null);

  /// «تحديث جديد» — null = هذه آخر نسخة (أو لا يُعرف). الدائرة الطافية تتبعه ([UpdateFloatingBubble]).
  static final ValueNotifier<UpdateAvailable?> available = ValueNotifier(null);
  static DateTime? _checkedAt;
  static Future<void>? _inflight;

  /// مهلة إعادة السؤال عند العودة للتطبيق — النسخة الجديدة تُنشر مرّةً بالأسبوعين، فلا داعي لأكثر.
  static const freshFor = Duration(hours: 6);

  /// ١٥ ديسمبر — المالك: «مع جمله حدث للمتع بيمزات احدث» (نصّ الخادم نفسه منذ اليوم: pro_settings.app_gate.message).
  static String get _fallbackMessage => tl('حدِّث التطبيق للتمتّع بميزاتٍ أحدث.');
  static const _fallbackStore = <String, String>{
    'android': 'https://play.google.com/store/apps/details?id=com.mysvcs.rad_mysvcs',
    'ios': 'https://apps.apple.com/app/id6770731907',
    'windows': 'https://apps.microsoft.com/detail/9P56SZQKPLTC',
    'macos': 'https://apps.apple.com/app/id6770731907',
  };

  /// صفحة التحديث المباشر (٢٦ نوفمبر، الخادم server/apkDist.js): «حدّث من Google Play» أو «تنزيل مباشر (APK)» — لأجهزة الكاشير بلا
  /// خدمات كوكل ولكلّ تنصيبٍ من ملفّ. الخادم يرسلها رابطاً لأندرويد (app_gate.store.android)؛ هنا احتياطٌ إن غاب رابطه.
  static const directPageUrl = 'https://pro.mysvcs.net/app/android';

  /// مثبِّتا Google Play ([AppVersion.installerStore]): المتجر نفسه، و«feedback» على أجهزةٍ قديمة جدّاً.
  static const _playInstallers = {'com.android.vending', 'com.google.android.feedback'};

  /// رابط «حدّث» لنظام [platform] من رابط الخادم [server] (قد يغيب). أندرويد يختار بمصدر التنصيب [installer] — المالك عبر 39:
  /// «من بلاي ⇒ بلاي مباشرة، غيره ⇒ الصفحة»:
  /// - من Google Play ⇒ صفحة التطبيق في بلاي (رابط الخادم إن كان رابط بلاي، وإلّا الثابت) — بلا نقرةٍ زائدة في صفحة التحديث.
  /// - غيره (APK مباشر، متجرٌ آخر، adb، أو لا يُعرف) ⇒ رابط الخادم (صفحة /app/android)، وبلا رابطٍ ⇒ [directPageUrl]. المجهول
  ///   للصفحة لأنّها الأسلم: زرّ بلاي فيها أوّلاً، وAPK بمفتاح الرفع لا يُنصَّب فوق نسخة بلاي.
  /// الأنظمة الأخرى كما كانت: رابط الخادم، وإلّا الافتراضيّ لنظامها.
  @visibleForTesting
  static String storeUrlFor(String platform, String? server, {String? installer}) {
    final s = (server ?? '').trim();
    if (platform == 'android') {
      if (_playInstallers.contains(installer)) return _isPlayUrl(s) ? s : _fallbackStore['android']!;
      return s.isNotEmpty ? s : directPageUrl;
    }
    return s.isNotEmpty ? s : (_fallbackStore[platform] ?? _fallbackStore['android']!);
  }

  static bool _isPlayUrl(String u) => u.startsWith('https://play.google.com/') || u.startsWith('market://');

  /// رابط «حدّث» لهذا الجهاز: نظامه + مصدر تنصيبه (يُقرأ مع النسخة قبل runApp ⇒ معروفٌ قبل أوّل ردّ 409).
  static String _storeFor(String platform, Object? server) =>
      storeUrlFor(platform, server?.toString(), installer: AppVersion.installerStore);

  static int get build => int.tryParse(AppVersion.buildNumber) ?? 0;

  @visibleForTesting
  static void debugReset() {
    required.value = null;
    available.value = null;
    _checkedAt = null;
    _inflight = null;
  }

  /// للصور والاختبار: الحال مباشرةً (بلا سؤال الخادم بعدها لمهلته).
  @visibleForTesting
  static void debugSetAvailable(UpdateAvailable? u) {
    available.value = u;
    _checkedAt = DateTime.now();
  }

  /// يُسأل الخادم إن مرّت [freshFor] منذ آخر سؤال (العودة للتطبيق) — طلبٌ واحدٌ جارٍ على الأكثر.
  static Future<void> ensureFresh() {
    final at = _checkedAt;
    if (at != null && DateTime.now().difference(at) < freshFor) return Future<void>.value();
    return _inflight ??= check().whenComplete(() => _inflight = null);
  }

  /// من ردّ `/api/app-gate`: `latest[النظام]` أحدث من هذه النسخة ⇒ [available]؛ وإلّا null. لا تعتمد على تفعيل الإجبار.
  @visibleForTesting
  static void readLatest(Map d) {
    final p = AppPlatform.deviceLabel;
    final latest = d['latest'] is Map ? (d['latest'] as Map)[p] : null;
    final latestBuild = latest is num ? latest.toInt() : int.tryParse('${latest ?? ''}');
    if (latestBuild == null || build <= 0 || build >= latestBuild) {
      available.value = null;
      return;
    }
    final store = d['store'] is Map ? (d['store'] as Map)[p]?.toString() : null;
    available.value = UpdateAvailable(storeUrl: _storeFor(p, store), latestBuild: latestBuild);
  }

  /// عند الإقلاع: الخادم يقول أقلّ نسخة لهذا النظام. خطأٌ أو خادمٌ أقدم ⇒ لا شيء (لا حجب بالظنّ).
  static Future<void> check() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/app-gate');
      final d = r.data?['data'];
      if (r.data?['success'] != true || d is! Map) return;
      _checkedAt = DateTime.now();
      // «تحديث جديد» أوّلاً — يعمل والإجبار مطفأ
      readLatest(d);
      if (d['enabled'] != true) return;
      final p = AppPlatform.deviceLabel;
      final min = d['min'] is Map ? (d['min'] as Map)[p] : null;
      final minBuild = min is num ? min.toInt() : int.tryParse('$min');
      if (minBuild == null || build <= 0 || build >= minBuild) return;
      final store = d['store'] is Map ? (d['store'] as Map)[p]?.toString() : null;
      required.value = UpdateRequired(
        message: (d['message']?.toString().trim().isNotEmpty ?? false) ? d['message'].toString() : _fallbackMessage,
        storeUrl: _storeFor(p, store),
        minBuild: minBuild,
      );
    } catch (e) {
      if (!kReleaseMode) debugPrint('[UpdateGate] check: $e');
    }
  }

  /// ردّ أيّ طلب (ApiClient.onResponse): `409 {code: APP_FORCE_UPDATE}` ⇒ الشاشة.
  static bool fromResponse(int? status, Object? data) {
    if (status != 409 || data is! Map || data['code'] != 'APP_FORCE_UPDATE') return false;
    final p = AppPlatform.deviceLabel;
    final min = data['min_build'];
    required.value = UpdateRequired(
      message: (data['message']?.toString().trim().isNotEmpty ?? false) ? data['message'].toString() : _fallbackMessage,
      storeUrl: _storeFor(p, data['store_url']),
      minBuild: min is num ? min.toInt() : null,
    );
    return true;
  }
}

/// يلفّ التطبيق كلّه (MaterialApp.builder): حين يُطلب التحديث تغطّي شاشته كلّ شيء ولا تُغلق.
class UpdateGateOverlay extends StatelessWidget {
  const UpdateGateOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<UpdateRequired?>(
        valueListenable: UpdateGate.required,
        builder: (_, req, __) => req == null
            ? child
            : Stack(children: [
                // ما تحتها لا يُلمس ولا يُقرأ بقارئ الشاشة
                ExcludeSemantics(child: AbsorbPointer(child: child)),
                Positioned.fill(child: UpdateRequiredView(req: req)),
              ]),
      );
}

class UpdateRequiredView extends StatelessWidget {
  const UpdateRequiredView({super.key, required this.req});
  final UpdateRequired req;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.bgSolid,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Sp.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const UpdateMark(),
                const SizedBox(height: Sp.lg),
                Text(tl('تحديثٌ مطلوب'), textAlign: TextAlign.center, style: AppType.title(color: AppColors.textHi)),
                const SizedBox(height: Sp.sm),
                Text(req.message, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textBody)),
                const SizedBox(height: Sp.sm),
                // ١٥ ديسمبر — المالك (على «نسختك: v3.0.37 (207) — المطلوبة: 215 أو أحدث»): «لو بس تقول نسختك قديمة حدث لآخر نسخة،
                // ما يحتاج تطلع رقم الإصدار ورقم السوفت» ⇒ بلا أرقام. و«فد رمز… من الشعار مالتنا… شايل تحديث» ⇒ [UpdateMark] أعلاه.
                Text(
                  tl('نسختك قديمة — حدِّث إلى آخر نسخة'),
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.rtl,
                  style: AppType.micro(color: AppColors.textMid),
                ),
                const SizedBox(height: Sp.xl),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.brand,
                      foregroundColor: AppColors.onBrand,
                      minimumSize: const Size.fromHeight(50),
                    ),
                    onPressed: () => launchUrl(Uri.parse(req.storeUrl), mode: LaunchMode.externalApplication),
                    icon: const Icon(LucideIcons.download300, size: 18),
                    label: Text(tl('حدّث الآن')),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// شعار شاشة «تحديثٌ مطلوب» (١٥ ديسمبر — المالك: «صمم لوجو… من الشعار مالتنا… شكل شايل تحديث… تصميم حلو من يمك»):
/// شعار التطبيق ببطاقته الهادئة (كـ`AccountLogo`) فوق هالةٍ خفيفة، وعلى زاويتها شارة سهمٍ للأعلى (تحديث) ونقاطٌ زخرفيّة (لا نجوم — رمز المساعد). زينةٌ لا وظيفة؛
/// ظهورٌ واحد ناعم (لا حركة دائمة — الشاشة تبقى ساكنة ولا تُتعب البطّاريّة ولا الاختبارات).
class UpdateMark extends StatelessWidget {
  const UpdateMark({super.key});

  static const double _card = 92;

  static Widget _dot(Color c, double size, double alpha) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: c.withValues(alpha: alpha)),
      );

  @override
  Widget build(BuildContext context) {
    final brand = AppColors.brand;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.86, end: 1),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutBack,
      builder: (_, s, child) => Transform.scale(scale: s, child: child),
      child: SizedBox(
        width: _card + 44,
        height: _card + 34,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // هالة
            Container(
              width: _card + 34,
              height: _card + 34,
              decoration: BoxDecoration(shape: BoxShape.circle, color: brand.withValues(alpha: 0.07)),
            ),
            // الشعار
            Container(
              width: _card,
              height: _card,
              decoration: Look.decor(BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.card),
                boxShadow: [BoxShadow(color: AppColors.brandSoftBg, blurRadius: 24, offset: const Offset(0, 10))],
              )),
              padding: const EdgeInsets.all(Sp.md),
              child: Image.asset('assets/images/logo.png', fit: BoxFit.contain, cacheWidth: 320),
            ),
            // شارة التحديث
            PositionedDirectional(
              end: 10,
              bottom: 2,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: brand,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.bgSolid, width: 3),
                ),
                child: const Icon(LucideIcons.arrowUp300, size: 18, color: AppColors.onBrand),
              ),
            ),
            // نقاطٌ زخرفيّة — لا نجوم: المالك «هذا الرمز مال النجمات مبين مال الذكاء… لا تخليه رموز النجمات» (النجوم رمز المساعد)
            PositionedDirectional(start: 16, top: 6, child: _dot(brand, 9, 0.55)),
            PositionedDirectional(start: 4, top: 28, child: _dot(brand, 5, 0.35)),
            PositionedDirectional(end: 4, top: 14, child: _dot(brand, 6, 0.4)),
          ],
        ),
      ),
    );
  }
}
