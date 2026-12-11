# flutter_inappwebview_android 1.1.3 — نسخةٌ محلّيّة بتعديلٍ واحد (١١ ديسمبر ٢٠٢٦)

الأصل: pub.dev `flutter_inappwebview_android` 1.1.3 (Apache-2.0، LICENSE هنا) بلا `example/` ولا `test/`.

التعديل الوحيد: `android/build.gradle` — `getDefaultProguardFile('proguard-android.txt')` ⇒ `'proguard-android-optimize.txt'`
(مرّتان). AGP 9 (`com.android.application` 9.0.1 في `android/settings.gradle.kts`) يرفض الأوّل أثناء تقييم السكربت فيفشل بناء
أندرويد كلّه («is no longer supported since it includes -dontoptimize»). الإصدار 1.2.0-beta.3 أصلحه بالسطر نفسه، لكنّه تجريبيّ.

يُستعمل عبر `dependency_overrides` في `pubspec.yaml`. حين يصدر إصدارٌ مستقرّ فيه الإصلاح: احذف المجلّد والتجاوز وارفع الإصدار.
المستعمِل: `lib/screens/network_devices/device_web_inapp.dart` (صفحة الجهاز داخل التطبيق ونوافذها).
