import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

/// تبدّل شبكة الهاتف (١٦ ديسمبر — «النت ينقطع ويرجع والتطبيق ما يعيد المحاولة»).
///
/// حين ترمش بيانات الهاتف يتغيّر غالباً عنوانه أو واجهته (رجوع الخطّ، مكالمةٌ تُسقط 4G، تبديل واي فاي ⇄ بيانات).
/// عندها: (١) المقابس الخاملة في حوض الطلبات ميّتة — طلبٌ يُكتب فيها ينتظر مهلة الردّ كاملةً ثمّ يصير «ربّما وصل»؛
/// (٢) محاولةٌ تنتظر عودة الشبكة يجب أن تُعاد فوراً لا بعد مهلتها.
///
/// لا إضافة أصليّة: قراءة عناوين الواجهات (`NetworkInterface.list`) كلّ ٣ ثوانٍ والتطبيق ظاهرٌ وحده (لا شيء بالخلفيّة)،
/// وأيّ اختلافٍ عن السابقة = تبدّل ⇒ [onChange] (مقابس جديدة — `ApiClient.resetConnections`) + إيقاظ [waitForChange].
/// لا يعمل تحت `flutter test` (يُشغَّل من main.dart وحده) — بلا مؤقّتٍ دوريّ يبقى بعد الاختبار.
class NetworkWatch with WidgetsBindingObserver {
  NetworkWatch._();

  static final NetworkWatch instance = NetworkWatch._();

  static const Duration period = Duration(seconds: 3);

  /// يزيد مع كلّ تبدّلٍ مرصود.
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  bool _started = false;
  Timer? _timer;
  String? _sig;
  void Function()? _onChange;
  final List<Completer<void>> _waiters = [];

  bool get started => _started;

  void start({void Function()? onChange}) {
    if (_started) return;
    _started = true;
    _onChange = onChange;
    WidgetsBinding.instance.addObserver(this);
    _tick();
    _timer = Timer.periodic(period, (_) => _tick());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_started) return;
    if (state == AppLifecycleState.resumed) {
      _tick();
      _timer ??= Timer.periodic(period, (_) => _tick());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _tick() async {
    try {
      final list = await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false);
      observe(signatureOf(list));
    } catch (_) {/* قراءةٌ تعذّرت — لا حكم */}
  }

  /// بصمة الواجهات وعناوينها (مرتّبة — ترتيب النظام لا يعني تبدّلاً).
  @visibleForTesting
  static String signatureOf(Iterable<NetworkInterface> list) {
    final parts = <String>[
      for (final i in list)
        for (final a in i.addresses) '${i.name}|${a.address}',
    ]..sort();
    return parts.join(',');
  }

  /// بصمةٌ جديدة: الأولى تُحفظ بلا حكم، وكلّ مختلفةٍ بعدها تبدّل.
  @visibleForTesting
  void observe(String sig) {
    final prev = _sig;
    _sig = sig;
    if (prev == null || prev == sig) return;
    changes.value = changes.value + 1;
    try {
      _onChange?.call();
    } catch (_) {/* لا يُسقط المراقب */}
    _wakeAll();
  }

  void _wakeAll() {
    final ws = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final c in ws) {
      if (!c.isCompleted) c.complete();
    }
  }

  /// انتظر [max] أو أوّل تبدّلٍ للشبكة، أيّهما أسبق. بلا مراقبٍ يعمل = انتظارٌ عاديّ.
  static Future<void> waitForChange(Duration max) {
    if (max <= Duration.zero) return Future<void>.value();
    final w = instance;
    final c = Completer<void>();
    w._waiters.add(c);
    final t = Timer(max, () {
      if (!c.isCompleted) c.complete();
    });
    return c.future.whenComplete(() {
      t.cancel();
      w._waiters.remove(c);
    });
  }

  @visibleForTesting
  void debugReset() {
    _timer?.cancel();
    _timer = null;
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _started = false;
    _sig = null;
    _onChange = null;
    _wakeAll();
  }

  /// للاختبار: بصمةٌ أوّليّة ومستدعٍ للتبدّل بلا مؤقّتٍ ولا مراقب دورة حياة.
  @visibleForTesting
  void debugArm({void Function()? onChange}) {
    _onChange = onChange;
  }
}
