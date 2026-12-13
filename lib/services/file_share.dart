import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:share_plus/share_plus.dart';

/// ما جرى لملفٍّ أُعطي لـ[FileShare.share].
enum FileShareResult {
  /// فُتحت ورقة المشاركة (الهاتف).
  shared,

  /// حُفظ حيث اختار المستخدم (الحاسبة — [FileShare.lastSaved]).
  saved,

  /// أغلق نافذة «حفظ باسم» بلا اختيار (الحاسبة) — لا شيء حدث.
  cancelled,
}

/// ورقة المشاركة للملفّات — بموضعٍ دائماً (٣٠ نوفمبر — المالك: «تصدير الديون بالتطبيق يكتب فشل… الويب شغال طبيعي»).
///
/// من iOS 26 صارت نافذة المشاركة منبثقةً على الآيفون نفسه (كانت كذلك على الآيباد وحده)، وshare_plus يرفضها بلا
/// `sharePositionOrigin`: `PlatformException(error, sharePositionOrigin: argument must be set, {{0, 0}, {0, 0}} must be
/// non-zero and within coordinate space of source view …)` ⇒ «فشل تصدير ملف الديون». مثبتٌ على محاكي iPhone 17 بـiOS 26.5 و27:
/// بلا موضع يرمي، وبموضع الزرّ تفتح النافذة والملفّ فيها. الأندرويد يتجاهل الموضع.
///
/// **الحاسبة (ويندوز/ماك/لينكس) تحفظ ولا تشارك** (١٣ ديسمبر — المالك: «بالحاسوب من اسوي شيرر ملف تصدير … يخرجه الملف بشكل
/// مشاركه وليس حفظ اريد حفظ الملف مثل حفظ الصورة مو يجبرني بمشاركه واستاب ويروح بس اسم»): نافذة «حفظ باسم» كـ«حفظ الصورة»
/// (`ImageSaver`) — مشاركة ويندوز كانت ترسل لواتساب اسم الملفّ وحده. كلّ تصديرٍ يمرّ من هنا (التقارير Excel/PDF، الديون،
/// المشتركون).
class FileShare {
  FileShare._();

  /// الاختبار: ما يُشارَك وموضعه بدل نافذة المنصّة.
  @visibleForTesting
  static Future<void> Function(List<XFile> files, {String? subject, String? text, required Rect origin})? debugSink;

  /// الحاسبة؟ (تُستبدل في الاختبارات). null ⇒ المنصّة — إلّا حين يُركَّب [debugSink] (اختبارات المشاركة تجري على حاسبة).
  @visibleForTesting
  static bool? debugDesktop;

  /// نافذة «حفظ باسم» ⇒ المسار المختار أو null إن أُغلقت. تُستبدل في الاختبارات (لا نافذة هناك).
  @visibleForTesting
  static Future<String?> Function(String suggestedName, String? ext) pickSavePath = _pickSavePath;

  /// آخر ملفٍّ حُفظ على الحاسبة (مساره الكامل) — لرسالة «حُفظ الملفّ».
  static String? lastSaved;

  static Future<Directory> Function() _tempDir = getTemporaryDirectory;

  /// مجلّد الملفّات المؤقّت (path_provider).
  static Future<Directory> temp() => _tempDir();

  /// الاختبار: مجلّدٌ بدل path_provider (لا منصّة هناك) — null يعيده.
  @visibleForTesting
  static set debugTempDir(Future<Directory> Function()? f) => _tempDir = f ?? getTemporaryDirectory;

  static bool get _platformDesktop => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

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

  /// [files] إلى ورقة المشاركة عند [origin] (من [originOf]) — وعلى الحاسبة نافذة «حفظ باسم» لكلّ ملفّ بدلها. يرمي إن تعذّر
  /// (المستدعي يقول «فشل…» كما كان)؛ إغلاق نافذة الحفظ ليس خطأً ([FileShareResult.cancelled]).
  static Future<FileShareResult> share(List<XFile> files, {required Rect origin, String? subject, String? text}) async {
    final sink = debugSink;
    if (debugDesktop ?? (sink == null && _platformDesktop)) return _saveAs(files);
    if (sink != null) {
      await sink(files, subject: subject, text: text, origin: origin);
      return FileShareResult.shared;
    }
    // ignore: deprecated_member_use
    await Share.shareXFiles(files, subject: subject, text: text, sharePositionOrigin: origin);
    return FileShareResult.shared;
  }

  static Future<FileShareResult> _saveAs(List<XFile> files) async {
    var saved = 0;
    for (final f in files) {
      final name = suggestedName(f.path);
      final ext = extOf(name);
      final picked = await pickSavePath(name, ext);
      if (picked == null || picked.trim().isEmpty) break; // أُغلقت ⇒ لا شيء بعدها
      final path = ext == null || picked.toLowerCase().endsWith('.$ext') ? picked : '$picked.$ext';
      await File(path).writeAsBytes(await f.readAsBytes(), flush: true);
      lastSaved = path;
      saved++;
    }
    return saved > 0 ? FileShareResult.saved : FileShareResult.cancelled;
  }

  static Future<String?> _pickSavePath(String suggestedName, String? ext) async {
    final loc = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: [
        if (ext != null) XTypeGroup(label: _typeLabel(ext), extensions: [ext]),
      ],
    );
    return loc?.path;
  }

  static String _typeLabel(String ext) => switch (ext) {
        'xlsx' || 'xls' => 'Excel',
        'pdf' => 'PDF',
        'csv' => 'CSV',
        _ => ext.toUpperCase(),
      };

  /// اسم الملفّ من مساره (الفاصلان: مسار ويندوز المؤقّت يُلصق به «/» في المستدعين).
  @visibleForTesting
  static String baseName(String path) => path.split(RegExp(r'[\\/]')).last;

  /// الاسم المقترح بنافذة «حفظ باسم»: اسم الملفّ وختمه بالملّي ثانية (`report_1797190000000.xlsx`) تاريخاً ووقتاً يُقرآن
  /// (`report_2026-12-13_2240.xlsx`). غيره كما هو.
  @visibleForTesting
  static String suggestedName(String path) {
    final base = baseName(path);
    return base.replaceFirstMapped(RegExp(r'_(\d{13})(?=\.[A-Za-z0-9]{1,8}$)'), (m) {
      final t = DateTime.fromMillisecondsSinceEpoch(int.parse(m[1]!));
      String two(int v) => v.toString().padLeft(2, '0');
      return '_${t.year}-${two(t.month)}-${two(t.day)}_${two(t.hour)}${two(t.minute)}';
    });
  }

  /// الامتداد بحروفٍ صغيرة (`xlsx`) أو null.
  @visibleForTesting
  static String? extOf(String name) => RegExp(r'\.([A-Za-z0-9]{1,8})$').firstMatch(name)?[1]?.toLowerCase();

  /// نصّ «حُفظ الملفّ: …» بعد حفظه على الحاسبة — null للمشاركة والإغلاق.
  static String? savedText(FileShareResult r) {
    final p = lastSaved;
    if (r != FileShareResult.saved || p == null) return null;
    return tl('حُفظ الملفّ: {0}', [baseName(p)]);
  }

  /// [savedText] رسالةً أسفل الشاشة — والمشاركة والإغلاق بلا شيء.
  static void savedNote(BuildContext context, FileShareResult r) {
    final text = savedText(r);
    if (text == null || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }
}
