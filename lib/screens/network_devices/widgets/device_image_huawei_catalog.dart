// صور أولتيات **هواوي** — يدويّة لا مولَّدة (١٨ ديسمبر ٢٠٢٦، طلب المالك «حمل لنا صور بدالة الهواوي»).
//
// المصدر: صفحات منتجات الموزّعين — لا ملفّات المصنّع الرسميّة: موقع هواوي (e.huawei.com) يردّ القراءة الآليّة
// بـ«Access Denied» ولم يُتجاوز. والنسبة إلى الطراز مثبتةٌ من الصفحة نفسها لا من اسم الملفّ: عنوان كلّ صفحةٍ يسمّي
// الطراز حرفيّاً، ووصف الصورة (alt) كذلك، وفُحصت كلّ صورةٍ بالعين (الهيكل وعدد الفتحات). قُصّ الهامش الأبيض، وصارت خلفيّتها البيضاء
// المتّصلة بالحافّة شفّافة (تندمج بالنهاريّ والليليّ)، وصُغّرت إلى ٨٠٠ بكسل WebP.
//
//   MA5608T     huatenmax.com «Huawei SmartAX MA5608T GPON OLT»          800×439 · sha256 776df0f8…
//   MA5683T     xponshop.com «Huawei MA5683T OLT»                          800×550 · sha256 1b9c0419…
//   MA5680T     xponshop.com «Huawei MA5680T OLT»                          800×776 · sha256 cd1dfbe1…
//   MA5800-X2   xponshop.com «Huawei MA5800-X2 OLT»                        800×328 · sha256 5f5d5aa3…
//   MA5800-X7   xponshop.com «Huawei MA5800-X7 OLT»                        800×513 · sha256 8de0995d…
//   MA5800-X15  xponshop.com «Huawei MA5800-X15 OLT»                       773×800 · sha256 7d9fd508…
//   MA5800-X17  xponshop.com «Huawei MA5800-X17 OLT»                       800×773 · sha256 d19426e9…
//
// ⚠️ **مطابقةٌ تامّة للرمز** (`DeviceImage.huaweiAssetFor`) وبوّابتها المصنّع: ‏MA5608T ليس MA5600T (اسم العائلة
// لا طرازٌ واحد)، ولا EA5800 مرادفاً لـMA5800، ولا رقم فتحاتٍ لغيره. ما ليس هنا يبقى بشارة العلامة «HW».
library;

/// الطراز القانونيّ (بأحرفٍ كبيرة وشرطة) ← مسار الصورة داخل `assets/devices-images/`.
const Map<String, String> kHuaweiCatalog = <String, String>{
  'MA5608T': 'huawei/MA5608T.webp',
  'MA5683T': 'huawei/MA5683T.webp',
  'MA5680T': 'huawei/MA5680T.webp',
  'MA5800-X2': 'huawei/MA5800-X2.webp',
  'MA5800-X7': 'huawei/MA5800-X7.webp',
  'MA5800-X15': 'huawei/MA5800-X15.webp',
  'MA5800-X17': 'huawei/MA5800-X17.webp',
};
