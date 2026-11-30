import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';

/// «السحب للرجوع» (٣٠ نوفمبر — المالك: «عملية سحب بدأ الرجوع، يعني مو اللي يدوس السهم الفوق… يقدر يسحب لليسار
/// لليمين حسب اللغة حتى يرجع للصفحة اللي قبلها»).
///
/// قبلها كان `CupertinoPageTransitionsBuilder` وحده: سحبٌ من شريطٍ عرضه ٢٠ نقطة على حافّة البداية فقط، ومطفأ تماماً بكلّ
/// صفحةٍ فيها `PopScope(canPop: false)` (تفاصيل الجهاز، المناطق، الأبراج، الفحص الجماعيّ…)، وصفحة المشترك تُفتح
/// `fullscreenDialog` فلا سحب فيها أصلاً.
///
/// هذا البنّاء: انتقال iOS نفسه + سحبٌ للرجوع باتّجاه اللغة (العربي: من اليمين لليسار، الإنجليزي: من اليسار لليمين):
///  ١) **الحافّة** (البداية، ٢٠ نقطة كالأصل): تغلب ما تحتها — تمرير الجداول والشرائح الأفقيّة.
///  ٢) **أيّ مكانٍ بالصفحة**: بأولويّةٍ أدنى من كلّ ما في الصفحة — التمرير الأفقيّ (جداول، شرائح، تبويبات، Slider،
///     Dismissible) يفوز بسحبته، والسحب الحرّ والتكبير (pan/scale: خرائط، رسم، توقيع، صور) يفوز قبله لأنّ عتبته أكبر
///     من عتبتها، ولا يبدأ فوق PlatformView (WebView، خريطة أصليّة)، ولا بالاتّجاه المعاكس، ولا حين يغلب الانزلاق الرأسيّ.
///
/// الصفحة التي تعترض رجوعها (`PopScope(canPop: false)` — تُرجع نتيجةً، تسأل «تأكيد الخروج»، مشغولة — أو لوحةٌ داخليّة
/// تُغلق أوّلاً) تُسحب أيضاً، وعند الإفلات يُسأل الرجوع نفسه (`maybePop`، كالسهم أعلى الصفحة وزرّ الرجوع بأندرويد):
/// إن أُغلقت أكملت خروجها من حيث تُركت، وإلّا عادت مكانها (ويظهر سؤالها إن كان لها سؤال).
///
/// «ملء الشاشة» (`fullscreenDialog`: الدفع، المحرّرات، عارض الباركود) يبقى نافذةً تصعد من الأسفل بلا سحبٍ جانبيّ كالأصل.
class SwipeBackPageTransitionsBuilder extends CupertinoPageTransitionsBuilder {
  const SwipeBackPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (route.fullscreenDialog) {
      return super.buildTransitions<T>(route, context, animation, secondaryAnimation, child);
    }
    return CupertinoPageTransition(
      primaryRouteAnimation: animation,
      secondaryRouteAnimation: secondaryAnimation,
      // وسط السحب: الصفحة تتبع الإصبع خطّيّاً (كالأصل).
      linearTransition: route.popGestureInProgress,
      child: SwipeBackDetector<T>(route: route, child: child),
    );
  }
}

/// متى يبدأ السحب، ومتى يُسأل الرجوع بدل الإغلاق المباشر.
abstract final class SwipeBack {
  /// عرض الحافّة التي يغلب فيها السحبُ ما تحته — ٢٠ كـiOS وFlutter (أو حشوة الحافّة إن كانت أعرض: الشقّ بالوضع الأفقيّ).
  static const double edgeWidth = 20;

  /// يبدأ السحب؟ صفحةٌ ليست الأولى، وهي الأعلى، ومستقرّة (لا انتقال جارٍ ولا صفحةٌ فوقها في طريق رجوعها)، ولا سحبٌ آخر جارٍ.
  static bool canStart(PageRoute<dynamic> route) {
    final nav = route.navigator;
    if (nav == null || route.isFirst || !route.isCurrent || route.fullscreenDialog) return false;
    if (!(route.animation?.isCompleted ?? false)) return false;
    if (!(route.secondaryAnimation?.isDismissed ?? false)) return false;
    return !nav.userGestureInProgress;
  }

  /// الصفحة تعترض رجوعها، أو فيها ما يُغلق قبلها (بحثٌ/تحديدٌ مفتوح): يُسأل الرجوع نفسه عند الإفلات.
  static bool vetoes(PageRoute<dynamic> route) =>
      route.willHandlePopInternally || route.popDisposition == RoutePopDisposition.doNotPop;
}

/// يلتقط السحب للرجوع فوق صفحةٍ واحدة — الحافّة بأولويّة، وبقيّة الصفحة بأولويّةٍ أدنى ممّا فيها.
class SwipeBackDetector<T> extends StatefulWidget {
  const SwipeBackDetector({super.key, required this.route, required this.child});

  final PageRoute<T> route;
  final Widget child;

  @override
  State<SwipeBackDetector<T>> createState() => _SwipeBackDetectorState<T>();
}

class _SwipeBackDetectorState<T> extends State<SwipeBackDetector<T>> {
  late final HorizontalDragGestureRecognizer _edge;
  late final _ContentSwipeRecognizer _content;
  _SwipeBackGesture<T>? _gesture;

  @override
  void initState() {
    super.initState();
    _edge = HorizontalDragGestureRecognizer(debugOwner: this);
    _content = _ContentSwipeRecognizer(debugOwner: this, backSign: () => _isRtl ? -1.0 : 1.0);
    for (final r in <DragGestureRecognizer>[_edge, _content]) {
      r
        ..onStart = _start
        ..onUpdate = _update
        ..onEnd = _end
        ..onCancel = _cancel;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // عتبات اللمس من الجهاز نفسه (أندرويد يعطيها أصغر من ١٨) — كما يفعل GestureDetector.
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    _edge.gestureSettings = settings;
    _content.gestureSettings = settings;
  }

  @override
  void dispose() {
    _edge.dispose();
    _content.dispose();
    final g = _gesture;
    _gesture = null;
    if (g != null) {
      // أُزيلت الصفحة وسط السحب: لا يبقى الملاح «في إيماءة» (كالأصل).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (g.navigator.mounted) g.navigator.didStopUserGesture();
      });
    }
    super.dispose();
  }

  bool get _isRtl => Directionality.of(context) == TextDirection.rtl;

  /// منطقيّاً: موجبٌ = باتّجاه الرجوع.
  double _logical(double v) => _isRtl ? -v : v;

  void _start(DragStartDetails d) {
    if (_gesture != null || !SwipeBack.canStart(widget.route)) return;
    _gesture = _SwipeBackGesture<T>(widget.route);
  }

  void _update(DragUpdateDetails d) {
    final g = _gesture;
    final w = context.size?.width ?? 0;
    if (g == null || w <= 0) return;
    g.update(_logical(d.primaryDelta! / w));
  }

  void _end(DragEndDetails d) {
    final g = _gesture;
    _gesture = null;
    if (g == null) return;
    final w = context.size?.width ?? 0;
    g.end(w <= 0 ? 0.0 : _logical(d.velocity.pixelsPerSecond.dx / w));
  }

  void _cancel() {
    final g = _gesture;
    _gesture = null;
    g?.end(0.0);
  }

  void _edgeDown(PointerDownEvent e) {
    if (SwipeBack.canStart(widget.route)) _edge.addPointer(e);
  }

  void _contentDown(PointerDownEvent e) {
    if (!SwipeBack.canStart(widget.route) || _overPlatformView(e.position)) return;
    _content.addPointer(e);
  }

  /// فوق WebView أو خريطةٍ أصليّة؟ لمساتها تذهب للمنصّة ولا تنافس بساحة Flutter كما يجب — فلا سحب من وسطها (الحافّة تبقى).
  bool _overPlatformView(Offset global) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final result = BoxHitTestResult();
    box.hitTest(result, position: box.globalToLocal(global));
    for (final entry in result.path) {
      final t = entry.target;
      if (t is PlatformViewRenderBox || t is RenderDarwinPlatformView) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final edge = math.max(_isRtl ? pad.right : pad.left, SwipeBack.edgeWidth);
    // المستمع الخارجيّ (بقيّة الصفحة) سلفٌ لمحتواها: ما بداخلها يُسجَّل قبله فيفوز بالتعادل. الحافّة فوق المحتوى: تُسجَّل قبله.
    return Listener(
      onPointerDown: _contentDown,
      behavior: HitTestBehavior.translucent,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          PositionedDirectional(
            start: 0,
            width: edge,
            top: 0,
            bottom: 0,
            child: Listener(
              key: const ValueKey('swipe-back-edge'),
              onPointerDown: _edgeDown,
              behavior: HitTestBehavior.translucent,
            ),
          ),
        ],
      ),
    );
  }
}

/// سحبٌ أفقيّ من وسط الصفحة: يقبل باتّجاه الرجوع وحده، بعد عتبةٍ أكبر من عتبة السحب الحرّ (pan/scale) فتفوز الخرائط
/// والرسم قبله، وحين يغلب الأفقيُّ الرأسيَّ بوضوح؛ ويتنحّى مبكّراً إن غلب الرأسيّ أو مشى الإصبع عكس الرجوع.
/// يبدأ من موضع اللمس (`DragStartBehavior.down`) فتلحق الصفحة الإصبع لا تتأخّر عنه بالعتبة.
class _ContentSwipeRecognizer extends HorizontalDragGestureRecognizer {
  _ContentSwipeRecognizer({super.debugOwner, required this.backSign})
      : super(supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.unknown,
        }) {
    dragStartBehavior = DragStartBehavior.down;
    // ولو بقي وحده بالساحة (لا شيء تحته يسحب) لا يبدأ قبل عتبته واتّجاهه.
    onlyAcceptDragOnThreshold = true;
  }

  /// +1 حين الرجوع = الإصبع يمشي يميناً (الإنجليزي)، −1 حين يمشي يساراً (العربي).
  final double Function() backSign;

  double _sign = 1;
  int? _pointer;
  Offset _origin = Offset.zero;
  Offset _moved = Offset.zero;
  bool _decided = false;

  /// اللمسة مشت عكس الرجوع أو غلب نزولها قبل العتبة: لا تنقلب رجوعاً بعدها — ولو بقي وحده بالساحة فقُبل افتراضاً.
  bool _spoiled = false;

  /// بلغت العتبة (بدأ السحب أو يبدأ الآن): بعدها يتبع الصفحةَ الإصبعُ بالاتّجاهين.
  bool _met = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_pointer != null) return; // إصبعٌ واحد يكفي
    _pointer = event.pointer;
    _sign = backSign();
    _origin = event.position;
    _moved = Offset.zero;
    _decided = false;
    _spoiled = false;
    _met = false;
    super.addAllowedPointer(event);
  }

  @override
  void acceptGesture(int pointer) {
    _decided = true;
    super.acceptGesture(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    _decided = true;
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && event.pointer == _pointer) {
      _moved = event.position - _origin;
      if (!_met && !_spoiled) {
        final slop = computeHitSlop(event.kind, gestureSettings);
        final back = _moved.dx * _sign;
        final vertical = _moved.dy.abs() > slop && _moved.dy.abs() > _moved.dx.abs();
        if (vertical || back < -slop) {
          _spoiled = true;
          if (!_decided) {
            resolve(GestureDisposition.rejected);
            return;
          }
        }
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) {
    if (_spoiled) return false;
    final back = _moved.dx * _sign;
    return _met = back > computePanSlop(pointerDeviceKind, gestureSettings) + 4 && back > 1.5 * _moved.dy.abs();
  }

  @override
  String get debugDescription => 'swipe back (content)';
}

// كالأصل في Flutter (cupertino/route.dart): سرعة القذف بعرض الشاشة في الثانية، ومدّة الإكمال بعد الإفلات ومنحناه.
const double _kMinFlingVelocity = 1.0;
const Duration _kDropDuration = Duration(milliseconds: 350);
const Curve _kDropCurve = Curves.fastEaseInToSlowEaseOut;

/// يحرّك انتقال الصفحة مع الإصبع، ويقرّر عند الإفلات: ترجع، أو تبقى، أو يُسأل رجوعها.
class _SwipeBackGesture<T> {
  _SwipeBackGesture(this.route)
      : navigator = route.navigator!,
        // ignore: invalid_use_of_protected_member
        controller = route.controller! {
    navigator.didStartUserGesture();
  }

  final PageRoute<T> route;
  final NavigatorState navigator;
  final AnimationController controller;

  /// [delta] بعرض الصفحة، موجبٌ باتّجاه الرجوع.
  void update(double delta) => controller.value -= delta;

  /// [velocity] بعرض الصفحة في الثانية، موجبٌ باتّجاه الرجوع.
  void end(double velocity) {
    final bool stay;
    if (!route.isCurrent) {
      // انتقل شيءٌ آخر وسط السحب: يقرّر وجودُها في الملاح لا الإصبع (كالأصل).
      stay = route.isActive;
    } else if (velocity.abs() >= _kMinFlingVelocity) {
      stay = velocity <= 0;
    } else {
      stay = controller.value > 0.5;
    }
    if (stay) {
      _settle();
    } else if (route.isCurrent && SwipeBack.vetoes(route)) {
      navigator.maybePop().whenComplete(() {
        if (!navigator.mounted) return;
        route.isActive ? _settle() : _leave();
      });
    } else {
      if (route.isCurrent) navigator.pop();
      _leave();
    }
  }

  void _settle() {
    controller.animateTo(1.0, duration: _kDropDuration, curve: _kDropCurve);
    _release();
  }

  void _leave() {
    if (controller.isAnimating) {
      controller.animateBack(0.0, duration: _kDropDuration, curve: _kDropCurve);
    }
    _release();
  }

  /// «انتهت الإيماءة» بعد اكتمال الحركة — ما دامت جاريةً يبقى الانتقال خطّيّاً (كالأصل).
  void _release() {
    if (!controller.isAnimating) {
      if (navigator.mounted) navigator.didStopUserGesture();
      return;
    }
    late final AnimationStatusListener listener;
    listener = (_) {
      if (navigator.mounted) navigator.didStopUserGesture();
      controller.removeStatusListener(listener);
    };
    controller.addStatusListener(listener);
  }
}
