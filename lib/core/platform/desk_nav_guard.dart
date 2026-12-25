import 'package:flutter/cupertino.dart' show CupertinoModalPopupRoute;
import 'package:flutter/material.dart' show ModalBottomSheetRoute;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// النقرة المزدوجة لا تفتح الصفحة مرّتين (المالك ٢٤ أكتوبر: «النقر على أي شي — شعارات، أي قائمة — مرّتين يفتح مرّتين
/// الصفحة، ومن ترجع لازم ترجع خطوتين — مشكلة عامّة بالتطبيق، مال ويندوز»).
///
/// السبب: النقرة الأولى تفتح الصفحة (أو النافذة) فوراً، والثانية تصل بعدها بجزءٍ من الثانية — وكثيراً قبل أن تُرسم
/// الصفحة الجديدة أصلاً (صفحةٌ ثقيلة البناء)، فتقع على الزرّ نفسه تحتها وتفتح نسخةً ثانية. والعلاج عامٌّ لا زرّاً زرّاً:
/// منذ لحظة الفتح (أو الرجوع) تُمتصّ النقرات حتى تُرسم الصفحة الجديدة ويكتمل انتقالها — ثلث ثانيةٍ تقريباً.
///
/// - [observer] لكلّ Navigator (المراقب لا يُشارك بين اثنين).
/// - [DeskNavGuardScope] فوق الـNavigator الجذريّ: يقرأ الحالة **لحظة النقر** (لا ينتظر إعادة رسم — النقرة الثانية
///   تصل غالباً قبل الإطار التالي).
/// - المدّة مدّة انتقال الصفحة نفسها، تُعدّ بالإطارات من أوّل إطارٍ لها (انظر [_hold]).
class DeskNavGuard {
  DeskNavGuard._();

  /// انتقالٌ جارٍ الآن ⇒ النقر يُمتصّ.
  static final ValueNotifier<bool> busy = ValueNotifier<bool>(false);

  static int _active = 0;

  /// أطول امتصاصٍ مهما طال انتقال الصفحة.
  static const Duration maxHold = Duration(milliseconds: 650);

  static NavigatorObserver observer() => _GuardObserver();

  /// الهاتف (٢٥ ديسمبر): القوائم وحدها — المنسدلة والمنبثقة. الحاسبة تمتصّ عند كلّ فتحٍ ورجوع ([observer])، والهاتف لا
  /// (لمسته غير الفأرة)، لكنّ ضغطة عنصر قائمةٍ أُغلقت أو أُزيلت تسدّ ما تحتها هناك أيضاً (انظر [isMenuRoute]).
  static NavigatorObserver menuObserver() => _MenuGuardObserver();

  /// مسار قائمةٍ منسدلة أو منبثقة: PopupRoute ليس حواراً ولا ورقةً سفليّة ولا نافذةً منبثقة. ضغطة عنصرها تسدّ «المسار
  /// الأعلى» (`Navigator.pop` بلا تحقّق أنّها هي الأعلى) — فإن أُزيلت القائمة أثناء بناء (القائمة المنسدلة تُستبدل وهي
  /// مفتوحة) بقي عنصرها القديم قابلاً للضغط حتى الإطار التالي، وفلاتر لا يمتصّ النقر لتنقّلٍ جرى وسط إطار، فتُسدّ الورقة
  /// تحتها بنتيجة القائمة: ورقةٌ تُرجع نوعاً ⇒ خطأ نوع (بلاغ ويندوز 221: «_DropdownRouteResult<String> is not a subtype of
  /// NetworkDevice?»)، وصفحةٌ بلا نوع ⇒ تُسدّ فعلاً بلا سبب. [_GuardObserver.didRemove] و[_MenuGuardObserver] يمتصّانها.
  @visibleForTesting
  static bool isMenuRoute(Route<dynamic> route) =>
      route is PopupRoute &&
      route is! RawDialogRoute &&
      route is! ModalBottomSheetRoute &&
      route is! CupertinoModalPopupRoute;

  /// من لحظة الفتح/الرجوع حتى يمرّ زمن انتقال الصفحة **محسوباً بالإطارات المرسومة** من أوّل إطارٍ لها — فالبناء الثقيل
  /// (إطارٌ أوّل يتأخّر) يُطيل الامتصاص بقدره، ولا مؤقّتات تبقى معلّقة. (لا يُقرأ من حالة حركة الصفحة: فلاتر يقلبها
  /// «مكتملة» لحظةً وهو يقيس انتقال Hero فيُفلت مبكّراً.)
  static void _hold(Route<dynamic> route, {required bool forward}) {
    if (route is! TransitionRoute) return;
    var hold = forward ? route.transitionDuration : route.reverseTransitionDuration;
    if (hold == Duration.zero) return;
    if (hold > maxHold) hold = maxHold;
    _active += 1;
    busy.value = true;
    Duration? start;
    void tick(Duration ts) {
      start ??= ts;
      if (ts - start! >= hold) {
        _active = _active > 0 ? _active - 1 : 0;
        if (_active == 0) busy.value = false;
        return;
      }
      SchedulerBinding.instance.scheduleFrameCallback(tick);
    }

    SchedulerBinding.instance.scheduleFrameCallback(tick);
  }

  @visibleForTesting
  static void debugReset() {
    _active = 0;
    busy.value = false;
  }
}

class _GuardObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // أوّل صفحةٍ في Navigator (بلا سابقة) تُبنى بلا انتقالٍ يُرى — لا امتصاص.
    if (previousRoute != null) DeskNavGuard._hold(route, forward: true);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => DeskNavGuard._hold(route, forward: false);

  /// الإزالة بلا حركة (removeRoute — منها قائمةٌ منسدلة استُبدلت وهي مفتوحة): ما أُزيل يبقى قابلاً للضغط حتى الإطار
  /// التالي ⇒ يُمتصّ النقر كالرجوع (٢٥ ديسمبر).
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => DeskNavGuard._hold(route, forward: false);
}

/// الهاتف: يمتصّ النقر بعد إغلاق قائمةٍ أو إزالتها وحدها — لا عند فتح الصفحات ولا الأوراق ولا الحوارات.
class _MenuGuardObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (DeskNavGuard.isMenuRoute(route)) DeskNavGuard._hold(route, forward: false);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (DeskNavGuard.isMenuRoute(route)) DeskNavGuard._hold(route, forward: false);
  }
}

/// يمتصّ النقر أثناء الانتقال — فوق الـNavigator الجذريّ (في `MaterialApp.builder`) فيشمل كلّ الأقسام والنوافذ.
/// الحالة تُقرأ وقت فحص النقرة نفسه، فيعمل من أوّل نقرةٍ بعد الفتح ولو لم يُرسم إطارٌ بعد.
class DeskNavGuardScope extends SingleChildRenderObjectWidget {
  const DeskNavGuardScope({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNavGuard();
}

class _RenderNavGuard extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // كـAbsorbPointer: النقرة داخل الحدود «أصابت» ولا تصل لشيءٍ تحتها.
    if (DeskNavGuard.busy.value) return size.contains(position);
    return super.hitTest(result, position: position);
  }
}

/// يتتبّع اسم الصفحة في قمّة Navigator قسمٍ — ليمنع غلاف الدسكتوب فتح صفحة شريط الأعلى نفسها مرّتين
/// (المالك ٢٥ أكتوبر: «نقر الإشعارات أكثر من مرّة يفتح أكثر من صفحة»). صفحات القسم الداخليّة بلا اسمٍ فلا تتعارض،
/// وصفحات الشريط باسمٍ فريد (`deskpage:<النوع>`). مراقبٌ لكلّ Navigator (لا يُشارَك).
class DeskNavStack extends NavigatorObserver {
  final List<String?> _names = [];

  /// اسم الصفحة في القمّة، أو null (الجذر أو صفحةٌ داخليّة بلا اسم).
  String? get topName => _names.isEmpty ? null : _names.last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _names.add(route.settings.name);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_names.isNotEmpty) _names.removeLast();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_names.isNotEmpty) _names.removeLast();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (_names.isNotEmpty) _names[_names.length - 1] = newRoute?.settings.name;
  }
}
