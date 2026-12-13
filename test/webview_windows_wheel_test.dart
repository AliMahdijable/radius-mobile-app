import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_windows/webview_windows.dart';

/// صفحة الجهاز على ويندوز (١٣ ديسمبر — المالك: «سكرول مايعمل حتى سحب وافلات بلاماوس ميعمل»): webview_windows 0.4.0 كان يرسل
/// العجلة إلى WebView2 عند النقطة (0,0) دائماً، والمتصفّح يمرّر العنصر الذي تحت النقطة — فصفحةٌ محتواها يتمرّر داخل إطارٍ أو عنصرٍ
/// (واجهات الراوترات والـONT: رأسٌ ثابت وقائمة ومحتوى يتمرّر وحده) لا تتحرّك بالعجلة لأنّ الزاوية العليا هي الرأس. النسخة المحلّيّة
/// (`third_party/webview_windows/PATCHED.md`) ترسلها حيث المؤشّر: الجزء الأصليّ (C++) بالنصّ، وجزء دارت بالحدث نفسه.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('io.jns.webview.win');
  const view = MethodChannel('io.jns.webview.win/5');
  const events = EventChannel('io.jns.webview.win/5/events');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(plugin, (call) async => call.method == 'initialize' ? {'textureId': 5} : null);
    m.setMockMethodCallHandler(view, (call) async {
      calls.add(call);
      return null;
    });
    m.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, __) {}));
  });

  tearDown(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(plugin, null);
    m.setMockMethodCallHandler(view, null);
    m.setMockStreamHandler(events, null);
  });

  test('النسخة المحلّيّة مستعملة، وجزؤها الأصليّ يرسل العجلة حيث المؤشّر لا عند (0,0)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('webview_windows:\n    path: third_party/webview_windows'));
    final lock = File('pubspec.lock').readAsStringSync();
    expect(lock, contains('path: "third_party/webview_windows"'));
    final cc = File('third_party/webview_windows/windows/webview.cc').readAsStringSync();
    final send = cc.substring(cc.indexOf('void Webview::SendScroll'), cc.indexOf('void Webview::SetScrollDelta'));
    expect(send, contains('POINT point = last_cursor_pos_;'));
    expect(send, isNot(contains('point.x = 0')));
    expect(send, isNot(contains('point.y = 0')));
    // ملفّات ويندوز بنهايات CRLF كما جاءت — التعديل لم يغيّر سطراً غيره
    expect(cc, contains('\r\n'));
    expect(cc.codeUnits.where((c) => c > 0x7f), isEmpty, reason: 'لا حرف غير ASCII في ملفّ C++ (يبنيه MSVC بـ/WX)');
  });

  testWidgets('العجلة: يُرسل موضع المؤشّر أوّلاً ثمّ مقدار التمرير — ولو لم تسبقها حركة', (t) async {
    final c = WebviewController();
    await c.initialize();
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.rtl,
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 40, top: 60),
          child: SizedBox(width: 400, height: 300, child: Webview(c)),
        ),
      ),
    ));
    await t.pump();
    calls.clear();
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    // الفأرة دخلت بلا حركةٍ فوق الصفحة (لا hover) ثمّ عجلة
    await t.sendEventToBinding(mouse.addPointer(location: const Offset(240, 210)));
    await t.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    await t.pump();
    final seq = calls.map((c) => c.method).where((m) => m == 'setCursorPos' || m == 'setScrollDelta').toList();
    expect(seq, ['setCursorPos', 'setScrollDelta']);
    expect(calls.firstWhere((c) => c.method == 'setCursorPos').arguments, [200.0, 150.0],
        reason: 'موضع المؤشّر داخل الصفحة (240−40، 210−60)');
    expect(calls.firstWhere((c) => c.method == 'setScrollDelta').arguments, [-0.0, -120.0]);
  });
}
