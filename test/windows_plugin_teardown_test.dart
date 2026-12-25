// كراش ويندوز عند الإغلاق (0xc0000005 / 0xc000041d في flutter_windows.dll+0x14f27 — النسخ 215–220) — حارس المصدر.
//
// عند إغلاق البرنامج يفصل المحرّك مراسله ثمّ يدمّر الإضافات (~FlutterWindowsEngine: SetEngine(nullptr) ثمّ Stop). إضافةٌ تمسح
// معالج قناتها بمدمّرها وقتها تقرأ محرّكاً زال داخل FlutterDesktopMessengerSetCallback (flutter_windows.cc:407 — بلا فحص بالإصدار).
// إضافتنا المنسوخة webview_windows كانت تفعلها حين تبقى صفحة جهازٍ مفتوحة لحظة الإغلاق (٣٣ حدثاً بأسبوع، فُكّ رمزها بالـPDB).
//
// لا يُبنى ولا يُشغَّل كود ويندوز على الماك؛ هذا الحارس يقرأ المصدر: يسقط إن عاد المسح بلا شرط (تحديث النسخة المنسوخة مثلاً)،
// أو ضُمّت إضافة ويندوز تمسح معالجاً بمدمّرها.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

/// جسم دالّةٍ يبدأ بـ[head] حتى قوسها المغلق المطابق.
String _body(String src, String head) {
  final at = src.indexOf(head);
  expect(at, isNonNegative, reason: 'لم يُعثر على «$head»');
  final open = src.indexOf('{', at);
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '{') depth++;
    if (src[i] == '}') {
      depth--;
      if (depth == 0) return src.substring(open, i + 1);
    }
  }
  fail('قوسٌ غير مغلق بعد «$head»');
}

void main() {
  const dir = 'third_party/webview_windows/windows';

  test('مدمّر جسر الويب لا يمسح معالج القناة حين زال المحرّك', () {
    final body = _body(_read('$dir/webview_bridge.cc'), 'WebviewBridge::~WebviewBridge()');
    final clear = body.indexOf('SetMethodCallHandler(nullptr)');
    expect(clear, isNonNegative, reason: 'المسح عند الإغلاق العاديّ للصفحة باقٍ (المحرّك حيّ وقتها)');
    final guard = body.indexOf('if (!engine_gone_)');
    expect(guard, isNonNegative, reason: 'المسح بلا شرط يعيد الكراش عند الإغلاق');
    expect(guard, lessThan(clear), reason: 'الشرط قبل المسح');
    // السطح يُفكّ دائماً: المحرّك نفسه حيّ حين تُدمَّر الإضافات (Stop ينادي المدمّرات قبل Shutdown)
    expect(body.indexOf('UnregisterTexture'), greaterThan(clear));
  });

  test('الإضافة تعلّم جسورها بزوال المحرّك قبل تدميرها', () {
    final body = _body(_read('$dir/webview_windows_plugin.cc'), 'WebviewWindowsPlugin::~WebviewWindowsPlugin()');
    final mark = body.indexOf('EngineGone()');
    final clear = body.indexOf('instances_.clear()');
    expect(mark, isNonNegative);
    expect(clear, isNonNegative);
    expect(mark, lessThan(clear));
    expect(_read('$dir/webview_bridge.h'), contains('void EngineGone() { engine_gone_ = true; }'));
  });

  test('لا مسح معالج قناةٍ آخر بلا شرط في مصدر الإضافة المنسوخة', () {
    final hits = <String>[];
    for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.cc') && !f.path.endsWith('.cpp') && !f.path.endsWith('.h')) continue;
      final lines = _read(f.path).split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (!RegExp(r'Set(MethodCall|Stream|Message)Handler\(\s*nullptr').hasMatch(lines[i])) continue;
        final guarded = i > 0 && lines[i - 1].contains('if (!engine_gone_)');
        if (!guarded) hits.add('${f.path}:${i + 1}');
      }
    }
    expect(hits, isEmpty, reason: 'مسح معالجٍ قد يجري بعد زوال المحرّك: $hits');
  });
}
