import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// دخول Google بأندرويد (٢٩ نوفمبر — المالك: «جان من ينقر المستخدم على كوكل … يفتحه الحسابات بنفس التطبيق نافذه صغيره هسه صار
/// يودي الى المتصفح»).
///
/// المقلِّص المحسَّن (R8، `android.r8.optimizedResourceShrinking=true` منذ 196) يحذف الموارد التي لا يُشار إليها من الكود، و
/// `default_web_client_id` (يولّده Gradle من عميل الويب type 3 في google-services.json) تقرؤه google_sign_in بأندرويد **باسمه وحده**
/// (getIdentifier) ⇒ حُذف من 196 و198، فصار كلّ دخولٍ «clientConfigurationError: serverClientId must be provided on Android» ⇒
/// المتصفّح تلقائيّاً (`AccountService.googleFailAction`) — وعلى بعض الأجهزة يفشل المتصفّح أيضاً («An internal error has occurred»).
/// تقارير client-diag: صفرٌ قبل 196، ثمّ ١٤–٥٩ يوميّاً من 3.0.28+196 و3.0.30+198.
///
/// الإصلاح: `tools:keep` في res/raw/keep.xml. والتحقّق من البناء نفسه: `aapt2 dump resources <apk> | grep default_web_client_id`.
void main() {
  test('keep.xml يحفظ default_web_client_id (نافذة حسابات Google) مع أصوات الإشعارات', () {
    final x = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    final m = RegExp(r'tools:keep="([^"]*)"').firstMatch(x);
    expect(m, isNotNull, reason: 'keep.xml بلا tools:keep');
    final keep = m!.group(1)!.split(',').map((e) => e.trim()).toSet();
    expect(keep, containsAll(<String>['@raw/*', '@string/default_web_client_id']));
  });

  test('المقلِّص المحسَّن مفعّل — وهو ما يجعل الحفظ لازماً (إن أُطفئ فالاختبار الأوّل ما زال صحيحاً)', () {
    final props = File('android/gradle.properties').readAsStringSync();
    expect(props.contains('android.r8.optimizedResourceShrinking=true'), isTrue);
  });

  test('google-services.json فيه عميل ويب (type 3) لتطبيق المدير — منه يولَّد default_web_client_id', () {
    final gs = jsonDecode(File('android/app/google-services.json').readAsStringSync()) as Map<String, dynamic>;
    final client = (gs['client'] as List).cast<Map<String, dynamic>>().firstWhere(
          (c) => (c['client_info'] as Map)['android_client_info']['package_name'] == 'com.mysvcs.rad_mysvcs',
        );
    final web = (client['oauth_client'] as List).cast<Map<String, dynamic>>().where((o) => o['client_type'] == 3);
    expect(web, isNotEmpty);
    expect('${web.first['client_id']}', endsWith('.apps.googleusercontent.com'));
  });
}
