import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// ورقة المشاركة للملفّات — بموضعٍ دائماً (٣٠ نوفمبر — المالك: «تصدير الديون بالتطبيق يكتب فشل… الويب شغال طبيعي»).
///
/// من iOS 26 صارت نافذة المشاركة منبثقةً على الآيفون نفسه (كانت كذلك على الآيباد وحده)، وshare_plus يرفضها بلا
/// `sharePositionOrigin`: `PlatformException(error, sharePositionOrigin: argument must be set, {{0, 0}, {0, 0}} must be
/// non-zero and within coordinate space of source view …)` ⇒ «فشل تصدير ملف الديون». مثبتٌ على محاكي iPhone 17 بـiOS 26.5 و27:
/// بلا موضع يرمي، وبموضع الزرّ تفتح النافذة والملفّ فيها. الأندرويد والحاسبة يتجاهلان الموضع.
class FileShare {
  FileShare._();

  /// الاختبار: ما يُشارَك وموضعه بدل نافذة المنصّة.
  @visibleForTesting
  static Future<void> Function(List<XFile> files, {String? subject, String? text, required Rect origin})? debugSink;

  static Future<Directory> Function() _tempDir = getTemporaryDirectory;

  /// مجلّد الملفّات المؤقّت (path_provider).
  static Future<Directory> temp() => _tempDir();

  /// الاختبار: مجلّدٌ بدل path_provider (لا منصّة هناك) — null يعيده.
  @visibleForTesting
  static set debugTempDir(Future<Directory> Function()? f) => _tempDir = f ?? getTemporaryDirectory;

  /// موضع النافذة من [context] (الزرّ الذي نُقر): مستطيله المرسوم مقصوصاً على الشاشة، وإلّا (لا رسم، خارج الشاشة، أو يغطّي
  /// أكثرها — سياق الشاشة كلّها) نقطةٌ وسط الشاشة 1×1 كـ`PhoneOutput`. غير فارغٍ وداخل حدود العرض دائماً — شرط share_plus على iOS.
  /// يُنادى قبل أيّ انتظار (السياق قد يُغلق بعده).
  static Rect originOf(BuildContext context) {
    final screen = _screenOf(context);
    final ro = context.mounted ? context.findRenderObject() : null;
    if (ro is RenderBox && ro.attached && ro.hasSize) {
      final r = (ro.localToGlobal(Offset.zero) & ro.size).intersect(screen);
      final big = r.width * r.height >= screen.width * screen.height / 2;
      if (r.width >= 1 && r.height >= 1 && !big) return r;
    }
    return Rect.fromCenter(center: screen.center, width: 1, height: 1);
  }

  static Rect _screenOf(BuildContext context) {
    final size = context.mounted ? MediaQuery.maybeSizeOf(context) : null;
    if (size != null && size.width >= 2 && size.height >= 2) return Offset.zero & size;
    final view = context.mounted ? View.maybeOf(context) : null;
    if (view != null && view.devicePixelRatio > 0) {
      final s = view.physicalSize / view.devicePixelRatio;
      if (s.width >= 2 && s.height >= 2) return Offset.zero & s;
    }
    return const Rect.fromLTWH(0, 0, 2, 2);
  }

  /// [files] إلى ورقة المشاركة عند [origin] (من [originOf]).
  static Future<void> share(List<XFile> files, {required Rect origin, String? subject, String? text}) async {
    final sink = debugSink;
    if (sink != null) return sink(files, subject: subject, text: text, origin: origin);
    // ignore: deprecated_member_use
    await Share.shareXFiles(files, subject: subject, text: text, sharePositionOrigin: origin);
  }
}
