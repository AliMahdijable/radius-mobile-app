import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/platform/desk_nav_guard.dart';

/// المالك ٢٤ أكتوبر: «النقر على أي شي — شعارات، أي قائمة — مرّتين يفتح مرّتين الصفحة، ومن ترجع لازم ترجع خطوتين —
/// مشكلة عامّة، مال ويندوز».
///
/// ما يحدث على الحاسبة: أزرار الشريط العلويّ والقائمة الجانبيّة وصفوف جدول المشتركين **خارج** الـNavigator الذي تُفتح
/// فيه الصفحة (قسمٌ أو لوحة التفاصيل)، فالصفحة الجديدة لا تغطّيها — والنقرة الثانية تقع على الزرّ نفسه فتفتح نسخةً
/// ثانية. هنا: زرٌّ فوق Navigator داخليّ يفتح فيه صفحة، كالجرس فوق القسم.
void main() {
  setUp(DeskNavGuard.debugReset);

  // مراقب القمّة (DeskNavStack) + منع تكديس صفحة الشريط — المالك ٢٥ أكتوبر: «نقر الإشعارات أكثر من مرّة يفتح أكثر من صفحة».
  testWidgets('DeskNavStack: يتتبّع اسم القمّة؛ والفتح المُزال-للتكرار يفتح مرّةً واحدة مهما تكرّر النقر', (t) async {
    final nav = GlobalKey<NavigatorState>();
    final obs = DeskNavStack();
    var inboxBuilds = 0;
    await t.pumpWidget(MaterialApp(
      home: Navigator(
        key: nav,
        observers: [obs],
        onGenerateRoute: (_) => MaterialPageRoute(settings: const RouteSettings(name: null), builder: (_) => const SizedBox()),
      ),
    ));
    await t.pump();
    expect(obs.topName, isNull, reason: 'الجذر بلا اسم');

    // نفس منطق _openPage في الغلاف: لا تدفع إن كانت القمّة بالاسم نفسه.
    void openInbox() {
      const name = 'deskpage:Inbox';
      if (obs.topName == name) return;
      nav.currentState!.push(MaterialPageRoute(
          settings: const RouteSettings(name: name),
          builder: (_) { inboxBuilds++; return const Text('inbox'); }));
    }

    openInbox(); await t.pumpAndSettle();
    openInbox(); await t.pumpAndSettle();
    openInbox(); await t.pumpAndSettle();
    expect(inboxBuilds, 1, reason: 'ثلاث نقرات ⇒ صفحةٌ واحدة');
    expect(obs.topName, 'deskpage:Inbox');
    expect(find.text('inbox'), findsOneWidget);

    // رجوعٌ واحد يُغلقها، ثمّ الفتح يعمل من جديد (مرّةً واحدة).
    nav.currentState!.pop(); await t.pumpAndSettle();
    expect(obs.topName, isNull);
    openInbox(); await t.pumpAndSettle();
    expect(inboxBuilds, 2);
    expect(find.text('inbox'), findsOneWidget);

    // صفحةٌ داخليّة بلا اسم فوقها لا تمنع فتح الإشعارات (أسماء مختلفة).
    nav.currentState!.push(MaterialPageRoute(builder: (_) => const Text('detail'))); await t.pumpAndSettle();
    expect(obs.topName, isNull);
    openInbox(); await t.pumpAndSettle();
    expect(inboxBuilds, 3, reason: 'الإشعارات تُفتح فوق صفحةٍ داخليّة');
  });

  Future<({List<int> pushes, GlobalKey<NavigatorState> inner})> pump(WidgetTester t, {required bool guard}) async {
    final pushes = <int>[0];
    final inner = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
      navigatorObservers: guard ? [DeskNavGuard.observer()] : const [],
      builder: (c, child) => guard ? DeskNavGuardScope(child: child!) : child!,
      home: Scaffold(
        body: Column(
          children: [
            TextButton(
              onPressed: () {
                pushes[0]++;
                inner.currentState!.push(MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Center(child: Text('الصفحة'))),
                ));
              },
              child: const Text('الجرس'),
            ),
            Expanded(
              child: Navigator(
                key: inner,
                observers: guard ? [DeskNavGuard.observer()] : const [],
                onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('القسم'))),
              ),
            ),
          ],
        ),
      ),
    ));
    return (pushes: pushes, inner: inner);
  }

  /// كم صفحةً مفتوحة فوق القسم (الصفحات المغطّاة تبقى مبنيّةً خارج الشاشة).
  int pages() => find.text('الصفحة', skipOffstage: false).evaluate().length;

  Future<void> doubleClick(WidgetTester t) async {
    final at = t.getCenter(find.text('الجرس'));
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 120)); // نقرةٌ مزدوجة عاديّة
    await t.tapAt(at);
    await t.pumpAndSettle();
  }

  testWidgets('بلا الحارس: النقرة المزدوجة على زرٍّ خارج القسم تفتح الصفحة مرّتين (ما يشكو منه المالك)', (t) async {
    final r = await pump(t, guard: false);
    await doubleClick(t);
    expect(r.pushes[0], 2);
    expect(pages(), 2);
  });

  testWidgets('مع الحارس: النقرة المزدوجة تفتح مرّة واحدة — والرجوع خطوةٌ واحدة', (t) async {
    final r = await pump(t, guard: true);
    await doubleClick(t);
    expect(r.pushes[0], 1);
    expect(pages(), 1);
    expect(DeskNavGuard.busy.value, isFalse);
    r.inner.currentState!.pop();
    await t.pumpAndSettle();
    expect(pages(), 0);
    expect(find.text('القسم'), findsOneWidget);
  });

  testWidgets('مع الحارس: نقرةٌ أثناء الرجوع لا تفتح شيئاً، وبعد الهدوء يعمل النقر كالعادة', (t) async {
    final r = await pump(t, guard: true);
    await t.tap(find.text('الجرس'));
    await t.pumpAndSettle();
    r.inner.currentState!.pop();
    await t.pump(const Duration(milliseconds: 60));
    await t.tap(find.text('الجرس'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(r.pushes[0], 1);
    expect(pages(), 0);
    await t.tap(find.text('الجرس'));
    await t.pumpAndSettle();
    expect(r.pushes[0], 2);
    expect(pages(), 1);
  });

  testWidgets('الحارس لا يعلق: يُفلت بعد الانتقال', (t) async {
    await pump(t, guard: true);
    await t.tap(find.text('الجرس'));
    expect(DeskNavGuard.busy.value, isTrue);
    await t.pump(const Duration(milliseconds: 16));
    expect(DeskNavGuard.busy.value, isTrue);
    await t.pump(DeskNavGuard.maxHold);
    expect(DeskNavGuard.busy.value, isFalse);
    await t.pumpAndSettle();
  });

  // ═══ ٢٥ ديسمبر — بلاغ ويندوز 221: «_DropdownRouteResult<String> is not a subtype of type 'NetworkDevice?' of 'result'» ═══
  // ضغطة عنصر القائمة المنسدلة تسدّ «المسار الأعلى» (Navigator.pop بلا تحقّق). قائمةٌ أُزيلت وسط إطار (القائمة المنسدلة استُبدلت وهي
  // مفتوحة، أو تبدّل اتّجاه الشاشة) يبقى عنصرها قابلاً للضغط حتى الإطار التالي، وفلاتر لا يمتصّ النقر لتنقّلٍ وسط إطار ⇒ الضغطة تسدّ
  // الورقة تحتها بنتيجة القائمة: خطأ نوع لورقةٍ تُرجع نوعاً، وسدٌّ بلا سبب لصفحةٍ بلا نوع.
  group('قائمةٌ أُزيلت وسط إطار ثمّ ضغطةٌ على عنصرها القديم', () {
    var taps = 0;

    Future<({Offset at, _MenuCapture cap})> openMenu(WidgetTester t, {required List<NavigatorObserver> observers}) async {
      taps = 0;
      final cap = _MenuCapture();
      await t.pumpWidget(MaterialApp(
        navigatorObservers: [...observers, cap],
        builder: (c, child) => DeskNavGuardScope(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showModalBottomSheet<int>(
                context: ctx,
                builder: (_) => SizedBox(
                  height: 300,
                  child: Center(
                    child: _Drop(onTapB: () => taps++),
                  ),
                ),
              ),
              child: const Text('افتح'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();
      await t.tap(find.text('أ'));
      await t.pumpAndSettle();
      expect(cap.menu, isNotNull, reason: 'القائمة لم تُفتح');
      return (at: t.getCenter(find.text('ب').last), cap: cap);
    }

    /// تُزال القائمة في نهاية إطار (لا بين إطارين — هناك يمتصّ فلاتر نفسه)، ثمّ تقع الضغطة قبل الإطار التالي.
    Future<List<String>> removeMidFrameThenTap(WidgetTester t, ({Offset at, _MenuCapture cap}) m) async {
      final seen = <String>[];
      final prev = FlutterError.onError;
      FlutterError.onError = (d) {
        seen.add(d.exceptionAsString());
        prev?.call(d);
      };
      try {
        final menu = m.cap.menu!;
        SchedulerBinding.instance.addPostFrameCallback((_) => menu.navigator!.removeRoute(menu));
        SchedulerBinding.instance.ensureVisualUpdate(); // إطارٌ تجري في آخره الإزالة
        await t.pump();
        expect(menu.isActive, isFalse, reason: 'القائمة لم تُزل');
        await t.tapAt(m.at);
        await t.pump();
      } finally {
        FlutterError.onError = prev;
      }
      t.takeException();
      await t.pumpAndSettle();
      return seen;
    }

    testWidgets('الحاسبة (DeskNavGuard.observer): الضغطة تُمتصّ — لا خطأ نوع، والورقة باقية', (t) async {
      final m = await openMenu(t, observers: [DeskNavGuard.observer()]);
      final errors = await removeMidFrameThenTap(t, m);
      expect(taps, 0, reason: 'عنصر القائمة المزالة لا يُضغط');
      expect(errors.where((e) => e.contains('_DropdownRouteResult')), isEmpty);
      expect(find.byType(_Drop), findsOneWidget, reason: 'الورقة لا تُسدّ');
    });

    testWidgets('الهاتف (DeskNavGuard.menuObserver): الضغطة تُمتصّ كذلك', (t) async {
      final m = await openMenu(t, observers: [DeskNavGuard.menuObserver()]);
      final errors = await removeMidFrameThenTap(t, m);
      expect(taps, 0);
      expect(errors.where((e) => e.contains('_DropdownRouteResult')), isEmpty);
      expect(find.byType(_Drop), findsOneWidget);
    });

    testWidgets('الهاتف: حارس القوائم لا يمتصّ بعد إغلاق ورقةٍ أو حوار (القوائم وحدها)', (t) async {
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [DeskNavGuard.menuObserver()],
        builder: (c, child) => DeskNavGuardScope(child: child!),
        home: const Scaffold(body: Text('الرئيسيّة')),
      ));
      showModalBottomSheet<void>(context: nav.currentContext!, builder: (_) => const SizedBox(height: 200, child: Text('ورقة')));
      await t.pumpAndSettle();
      nav.currentState!.pop();
      expect(DeskNavGuard.busy.value, isFalse);
      await t.pumpAndSettle();
      showDialog<void>(context: nav.currentContext!, builder: (_) => const AlertDialog(content: Text('حوار')));
      await t.pumpAndSettle();
      nav.currentState!.pop();
      expect(DeskNavGuard.busy.value, isFalse);
      await t.pumpAndSettle();
    });

    test('isMenuRoute: القائمة نعم؛ الحوار والورقة والنافذة المنبثقة لا', () {
      expect(DeskNavGuard.isMenuRoute(_TestMenuRoute()), isTrue);
      expect(DeskNavGuard.isMenuRoute(MaterialPageRoute<void>(builder: (_) => const SizedBox())), isFalse);
      expect(DeskNavGuard.isMenuRoute(RawDialogRoute<void>(pageBuilder: (_, __, ___) => const SizedBox())), isFalse);
      expect(DeskNavGuard.isMenuRoute(ModalBottomSheetRoute<void>(builder: (_) => const SizedBox(), isScrollControlled: false)), isFalse);
    });
  });
}

/// يلتقط مسار القائمة المنسدلة حين يُفتح.
class _MenuCapture extends NavigatorObserver {
  Route<dynamic>? menu;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (DeskNavGuard.isMenuRoute(route)) menu = route;
  }
}

class _TestMenuRoute extends PopupRoute<void> {
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);
  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => const SizedBox();
}

class _Drop extends StatefulWidget {
  const _Drop({required this.onTapB});
  final VoidCallback onTapB;
  @override
  State<_Drop> createState() => _DropState();
}

class _DropState extends State<_Drop> {
  String v = 'أ';
  @override
  Widget build(BuildContext context) => DropdownButton<String>(
        value: v,
        items: [
          const DropdownMenuItem(value: 'أ', child: Text('أ')),
          DropdownMenuItem(value: 'ب', onTap: widget.onTapB, child: const Text('ب')),
        ],
        onChanged: (x) => setState(() => v = x ?? v),
      );
}
