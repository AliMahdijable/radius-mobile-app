// «السحب للرجوع» (٣٠ نوفمبر — المالك: «عملية سحب بدأ الرجوع، يعني مو اللي يدوس السهم الفوق… يسحب لليسار لليمين
// حسب اللغة حتى يرجع للصفحة اللي قبلها»). core/widgets/swipe_back.dart: الحافّة بأولويّة + أيّ مكانٍ بالصفحة بأولويّةٍ أدنى
// ممّا فيها، والصفحات التي تعترض رجوعها تُسأل (maybePop)، وصفحة المشترك والإعدادات صفحتان من الجانب لا fullscreenDialog.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/widgets/swipe_back.dart';

ThemeData _theme() => ThemeData(
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: SwipeBackPageTransitionsBuilder(),
        TargetPlatform.iOS: SwipeBackPageTransitionsBuilder(),
      }),
    );

/// تطبيقٌ بصفحةٍ أولى «الأولى» — الشاشة 800×600 (الوسط 400،300؛ حافّة البداية بالعربي يمين: x > 780).
Future<NavigatorState> _app(WidgetTester tester, {TextDirection dir = TextDirection.rtl}) async {
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: key,
    theme: _theme(),
    builder: (context, child) => Directionality(textDirection: dir, child: child!),
    home: const Scaffold(body: Center(child: Text('الأولى'))),
  ));
  return key.currentState!;
}

Future<T?> _push<T>(WidgetTester tester, NavigatorState nav, Widget page, {bool fullscreenDialog = false}) {
  final f = nav.push<T>(MaterialPageRoute<T>(builder: (_) => page, fullscreenDialog: fullscreenDialog));
  return f;
}

Widget _page(String title, {Widget? body}) =>
    Scaffold(appBar: AppBar(title: Text(title)), body: body ?? Center(child: Text('محتوى $title')));

/// سحبٌ بطيء (بلا قذف) — يُقرّر بالموضع: أكثر من نصف الشاشة يرجع.
Future<void> _drag(WidgetTester tester, Offset from, Offset by) async {
  final g = await tester.startGesture(from);
  const steps = 20;
  for (var i = 0; i < steps; i++) {
    await g.moveBy(by / steps.toDouble(), timeStamp: Duration(milliseconds: 40 * (i + 1)));
    await tester.pump(const Duration(milliseconds: 40));
  }
  // وقفةٌ قبل الرفع: السرعة صفر فيُقرّر الموضع وحده.
  await tester.pump(const Duration(milliseconds: 300));
  await g.up(timeStamp: const Duration(milliseconds: 40 * steps + 300));
  await tester.pumpAndSettle();
}

bool _shown(String text) => find.text(text).hitTestable().evaluate().isNotEmpty;

class _FakePlatformView extends PlatformViewController {
  @override
  int get viewId => 7;
  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {}
  @override
  Future<void> dispose() async {}
  @override
  Future<void> clearFocus() async {}
}

void main() {
  group('العربي — الرجوع من اليمين لليسار', () {
    testWidgets('من وسط الصفحة: سحبٌ لليسار يرجع للصفحة السابقة', (tester) async {
      final nav = await _app(tester);
      _push<void>(tester, nav, _page('المشترك'));
      await tester.pumpAndSettle();
      expect(_shown('محتوى المشترك'), isTrue);
      await _drag(tester, const Offset(400, 300), const Offset(-520, 0));
      expect(_shown('الأولى'), isTrue);
      expect(find.text('محتوى المشترك'), findsNothing);
      expect(nav.userGestureInProgress, isFalse);
    });

    testWidgets('سحبٌ قصير بطيء يعيد الصفحة مكانها', (tester) async {
      final nav = await _app(tester);
      _push<void>(tester, nav, _page('المشترك'));
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 300), const Offset(-200, 0));
      expect(_shown('محتوى المشترك'), isTrue);
      expect(nav.userGestureInProgress, isFalse);
    });

    testWidgets('قذفٌ سريع قصير يرجع (بالسرعة لا بالمسافة)', (tester) async {
      final nav = await _app(tester);
      _push<void>(tester, nav, _page('المشترك'));
      await tester.pumpAndSettle();
      await tester.flingFrom(const Offset(400, 300), const Offset(-160, 0), 1600);
      await tester.pumpAndSettle();
      expect(_shown('الأولى'), isTrue);
    });

    testWidgets('العكس (لليمين) لا يرجع', (tester) async {
      final nav = await _app(tester);
      _push<void>(tester, nav, _page('المشترك'));
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(300, 300), const Offset(450, 0));
      expect(_shown('محتوى المشترك'), isTrue);
    });

    testWidgets('لمسةٌ بدأت عكس الرجوع أو نزولاً لا تنقلب رجوعاً بعدها', (tester) async {
      final nav = await _app(tester);
      _push<void>(tester, nav, _page('المشترك'));
      await tester.pumpAndSettle();
      Future<void> zigzag(Offset first) async {
        final g = await tester.startGesture(const Offset(400, 300));
        for (var i = 1; i <= 5; i++) {
          await g.moveBy(first / 5, timeStamp: Duration(milliseconds: 40 * i));
          await tester.pump(const Duration(milliseconds: 40));
        }
        for (var i = 1; i <= 20; i++) {
          await g.moveBy(const Offset(-30, 0), timeStamp: Duration(milliseconds: 200 + 40 * i));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await g.up(timeStamp: const Duration(milliseconds: 1400));
        await tester.pumpAndSettle();
      }

      await zigzag(const Offset(100, 0)); // لليمين أوّلاً (عكس الرجوع بالعربي)
      expect(_shown('محتوى المشترك'), isTrue);
      await zigzag(const Offset(0, 80)); // نزولاً أوّلاً
      expect(_shown('محتوى المشترك'), isTrue);
    });

    testWidgets('الصفحة الأولى لا تُسحب (لا شيء قبلها)', (tester) async {
      await _app(tester);
      await _drag(tester, const Offset(400, 300), const Offset(-520, 0));
      expect(_shown('الأولى'), isTrue);
    });

    testWidgets('الانزلاق الرأسيّ يمرّر القائمة ولا يرجع', (tester) async {
      final nav = await _app(tester);
      final ctrl = ScrollController();
      _push<void>(
        tester,
        nav,
        _page('القائمة',
            body: ListView(controller: ctrl, children: [for (var i = 0; i < 60; i++) SizedBox(height: 50, child: Text('صفّ $i'))])),
      );
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 400), const Offset(-90, -300));
      expect(ctrl.offset, greaterThan(100));
      expect(find.text('القائمة'), findsOneWidget);
    });

    testWidgets('قائمةٌ أفقيّة بوسط الصفحة تتمرّر هي — ومن الحافّة اليمنى يرجع', (tester) async {
      final nav = await _app(tester);
      final ctrl = ScrollController();
      _push<void>(
        tester,
        nav,
        _page('الشرائح',
            body: SizedBox(
              height: 200,
              child: ListView(
                controller: ctrl,
                scrollDirection: Axis.horizontal,
                children: [for (var i = 0; i < 30; i++) SizedBox(width: 100, child: Text('شريحة $i'))],
              ),
            )),
      );
      await tester.pumpAndSettle();
      // وسط الشرائح: التمرير الأفقيّ يفوز بالاتّجاهين (بالعربي لليمين يتقدّم، ولليسار — اتّجاه الرجوع — يعود بها)
      await _drag(tester, const Offset(200, 150), const Offset(420, 0));
      final moved = ctrl.offset;
      expect(moved, greaterThan(100));
      await _drag(tester, const Offset(600, 150), const Offset(-200, 0));
      expect(ctrl.offset, lessThan(moved));
      expect(find.text('الشرائح'), findsOneWidget);
      // حافّة البداية (اليمين بالعربي) فوق الشرائح نفسها: الرجوع يغلب
      await _drag(tester, const Offset(792, 150), const Offset(-560, 0));
      expect(_shown('الأولى'), isTrue);
    });

    testWidgets('السحب الحرّ (رسم/خريطة) يأخذ سحبته ولا ترجع الصفحة', (tester) async {
      final nav = await _app(tester);
      var pans = 0;
      _push<void>(
        tester,
        nav,
        _page('الرسم',
            body: Center(
              child: GestureDetector(
                onPanUpdate: (_) => pans++,
                child: Container(width: 400, height: 300, color: const Color(0xFF00AA00)),
              ),
            )),
      );
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 320), const Offset(-180, 0));
      expect(pans, greaterThan(0));
      expect(find.text('الرسم'), findsOneWidget);
    });

    testWidgets('فوق PlatformView (WebView/خريطة أصليّة): لا سحب من وسطها', (tester) async {
      final nav = await _app(tester);
      _push<void>(
        tester,
        nav,
        _page('الويب',
            body: Center(
              child: SizedBox(
                width: 500,
                height: 400,
                child: PlatformViewSurface(
                  controller: _FakePlatformView(),
                  hitTestBehavior: PlatformViewHitTestBehavior.opaque,
                  gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
                ),
              ),
            )),
      );
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(450, 320), const Offset(-400, 0));
      expect(find.text('الويب'), findsOneWidget);
    });

    testWidgets('نافذة «ملء الشاشة» (الدفع والمحرّرات) تبقى بلا سحبٍ جانبيّ', (tester) async {
      final nav = await _app(tester);
      _push<void>(tester, nav, _page('الدفع'), fullscreenDialog: true);
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 300), const Offset(-520, 0));
      await _drag(tester, const Offset(795, 300), const Offset(-560, 0));
      expect(_shown('محتوى الدفع'), isTrue);
    });
  });

  group('الصفحات التي تعترض رجوعها — يُسأل الرجوع نفسه كالسهم', () {
    testWidgets('PopScope تُرجع نتيجة (تفاصيل الجهاز، المناطق…): السحب يرجع بالنتيجة', (tester) async {
      final nav = await _app(tester);
      final result = _push<String>(
        tester,
        nav,
        Builder(
          builder: (ctx) => PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) Navigator.pop(ctx, 'تغيّر');
            },
            child: _page('الجهاز'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 300), const Offset(-520, 0));
      expect(_shown('الأولى'), isTrue);
      expect(await result, 'تغيّر');
      expect(nav.userGestureInProgress, isFalse);
    });

    testWidgets('مشغولة (canPop:false بلا إغلاق): تعود مكانها', (tester) async {
      final nav = await _app(tester);
      var asked = 0;
      _push<void>(
        tester,
        nav,
        PopScope(canPop: false, onPopInvokedWithResult: (didPop, _) => asked++, child: _page('مشغولة')),
      );
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 300), const Offset(-520, 0));
      expect(asked, 1);
      expect(_shown('محتوى مشغولة'), isTrue);
      expect(nav.userGestureInProgress, isFalse);
      // ومن الحافّة كذلك (كانت مطفأةً تماماً على هذه الصفحات)
      await _drag(tester, const Offset(795, 300), const Offset(-560, 0));
      expect(asked, 2);
      expect(_shown('محتوى مشغولة'), isTrue);
    });

    testWidgets('«تأكيد الخروج»: تعود الصفحة ويظهر سؤالها، و«نعم» يخرج', (tester) async {
      final nav = await _app(tester);
      _push<void>(
        tester,
        nav,
        Builder(
          builder: (ctx) => PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) async {
              if (didPop) return;
              final ok = await showDialog<bool>(
                context: ctx,
                builder: (d) => AlertDialog(
                  content: const Text('تخرج بلا حفظ؟'),
                  actions: [TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('نعم'))],
                ),
              );
              if (ok == true && ctx.mounted) Navigator.pop(ctx);
            },
            child: _page('المحرّر'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 300), const Offset(-520, 0));
      expect(find.text('تخرج بلا حفظ؟'), findsOneWidget);
      expect(find.text('محتوى المحرّر'), findsOneWidget);
      await tester.tap(find.text('نعم'));
      await tester.pumpAndSettle();
      expect(_shown('الأولى'), isTrue);
    });
  });

  group('الإنجليزي — الرجوع من اليسار لليمين', () {
    testWidgets('سحبٌ لليمين يرجع، ولليسار لا', (tester) async {
      final nav = await _app(tester, dir: TextDirection.ltr);
      _push<void>(tester, nav, _page('Subscriber'));
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(400, 300), const Offset(-450, 0));
      expect(_shown('محتوى Subscriber'), isTrue);
      await _drag(tester, const Offset(300, 300), const Offset(480, 0));
      expect(_shown('الأولى'), isTrue);
    });

    testWidgets('الحافّة اليسرى بالإنجليزي', (tester) async {
      final nav = await _app(tester, dir: TextDirection.ltr);
      _push<void>(tester, nav, _page('Subscriber'));
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(5, 300), const Offset(560, 0));
      expect(_shown('الأولى'), isTrue);
    });
  });

  group('حرّاس المصدر', () {
    test('ثيم التطبيق: الهاتفان على SwipeBackPageTransitionsBuilder', () {
      final src = File('lib/main.dart').readAsStringSync();
      expect(src, contains('TargetPlatform.android: SwipeBackPageTransitionsBuilder()'));
      expect(src, contains('TargetPlatform.iOS: SwipeBackPageTransitionsBuilder()'));
    });

    test('صفحة المشترك والإعدادات لا تُفتحان fullscreenDialog (لا سحب فيها)', () {
      final offenders = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final s = f.readAsStringSync();
        for (final m in RegExp(r'fullscreenDialog:\s*true').allMatches(s)) {
          final from = (m.start - 300).clamp(0, s.length);
          final to = (m.end + 300).clamp(0, s.length);
          final around = s.substring(from, to);
          if (around.contains('SubscriberDetailScreen(') || around.contains('SettingsScreen(')) {
            offenders.add('${f.path}:${'\n'.allMatches(s.substring(0, m.start)).length + 1}');
          }
        }
      }
      expect(offenders, isEmpty);
    });
  });
}
