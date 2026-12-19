import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import 'package_image.dart';

/// شعار الشركة صورةً مرفوعة (٢٠ ديسمبر ٢٠٢٦ — المالك عن «معلومات الشركة»: «مال انه يخلي رابط URL للشركة، هاي الغيها سويها صورة
/// مضغوطة، شلون هسه احنا دا نسوي وبقية الامور»).
///
/// كصورة الباقة ([preparePackageImage]): أطول ضلعٍ [logoImageMaxSide] بكسل بنسبتها (لا قصّ — الشعار العريض يبقى كاملاً)، بلا EXIF،
/// PNG لما فيه شفافيّة حقيقيّة وإلّا JPEG — تحت 300 ك.ب. تُرسل مع «حفظ» معلومات الشركة (`logo_data`)، والخادم (server/portalLogo.js)
/// يفحصها ويخزّنها ويكتب `logo_url` = عنوانها على نطاقنا — فيراها المشترك بتطبيق MyServices والموقع كأيّ شعار.

const logoImageMaxSide = 512;

/// عنوان شعارٍ رفعه الوكيل (على خادمنا) — كـHOSTED_RE في الخادم.
final _uploadedRe = RegExp(
  r'^https://(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)*mysvcs\.net/api/portal/logo-img/[1-9][0-9]{0,9}-[0-9a-f]{12}\.(?:webp|png|jpg)$',
  caseSensitive: false,
);

bool isUploadedLogo(String? url) => url != null && _uploadedRe.hasMatch(url.trim());

/// يختار صورةً من المعرض ويضغطها شعاراً. null = ألغى. [PackageImageError] = تعذّرت.
typedef LogoImagePicker = Future<PreparedPackageImage?> Function();

(PreparedPackageImage?, String?) _prepareLogoInIsolate(Uint8List raw) {
  try {
    return (preparePackageImage(raw, maxSide: logoImageMaxSide), null);
  } on PackageImageError catch (e) {
    return (null, e.reason);
  } catch (_) {
    return (null, 'decode');
  }
}

Future<PreparedPackageImage?> pickLogoImage() async {
  final XFile? f;
  try {
    f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 95,
      requestFullMetadata: false,
    );
  } catch (_) {
    throw const PackageImageError('decode');
  }
  if (f == null) return null;
  final raw = await f.readAsBytes();
  if (raw.isEmpty) throw const PackageImageError('decode');
  final (PreparedPackageImage?, String?) r;
  try {
    r = await compute(_prepareLogoInIsolate, raw);
  } catch (_) {
    throw const PackageImageError('decode');
  }
  if (r.$1 == null) throw PackageImageError(r.$2 ?? 'decode');
  return r.$1;
}
