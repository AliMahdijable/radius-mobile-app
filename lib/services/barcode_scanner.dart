import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

// ══════════════════════════════════════════════════════════════════════
// قارئ الباركود (USB أو بلوتوث) في «المبيعات» (١٩ ديسمبر — المالك: «جهاز الباركود ريدر هم دعمه»). القارئ يكتب كلوحة مفاتيح:
// محارف الكود بفواصل لا يكتبها إنسان (بضع ملّي ثوانٍ) ثمّ Enter. يُلتقط من الشاشة كلّها — لا من خانة البحث وحدها — ويذهب الكود
// لآخر من طلبه وهو ظاهر (نافذة البيع فوق الصفحة تأخذه قبلها؛ نافذةٌ أخرى فوقهما بلا قارئ ⇒ لا أحد). ما كتبه القارئ في خانةٍ
// مركَّزٍ عليها يُمسح منها. نسخة الويب lib/barcode-scanner.ts — الحدود نفسها.
//
// ⚠️ ترتيب Flutter (services/hardware_keyboard.dart): معالجات HardwareKeyboard أوّلاً ثمّ شجرة التركيز **دائماً** — فـEnter الذي
// أكمل قراءةً يصل الزرّ المركَّز (اختصار التفعيل) مهما ردّ معالجنا. [BarcodeScanScope] يضع Focus فوق شاشته يبتلع ذلك المفتاح
// بعينه ([BarcodeScanner.swallows]) قبل اختصارات التطبيق. وردّ «handled» من معالجنا يمنعه عن المنصّة (لا إرسال خانةٍ ولا سطر).
// ══════════════════════════════════════════════════════════════════════

/// المنطق النقيّ: كلّ محرفٍ بعد الأوّل بفاصلٍ ≤ [maxGap]، وEnter بفاصلٍ ≤ ٣×[maxGap]، وطولٌ ≥ [minLen].
class ScanBuffer {
  ScanBuffer({this.maxGap = const Duration(milliseconds: 40), this.minLen = 4});

  final Duration maxGap;
  final int minLen;
  String _buf = '';
  Duration? _last;

  /// مفتاحٌ بوقته ⇒ الكود حين تكتمل قراءةٌ بـEnter، وإلّا null. [char] محرف المفتاح (null لمفتاحٍ بلا محرف)، [modifier] Shift
  /// وأمثاله (تسبق الحروف الكبيرة من بعض القرّاء — لا تقطع القراءة).
  String? feed({String? char, bool enter = false, bool modifier = false, required Duration at}) {
    final gap = _last == null ? null : at - _last!;
    _last = at;
    if (enter) {
      final code = _buf;
      _buf = '';
      return code.length >= minLen && gap != null && gap <= maxGap * 3 ? code : null;
    }
    if (modifier) return null;
    if (char == null || char.runes.length != 1 || char.codeUnitAt(0) < 0x20 || char.codeUnitAt(0) == 0x7f) {
      _buf = '';
      return null;
    }
    _buf = gap != null && gap <= maxGap && _buf.isNotEmpty ? _buf + char : char;
    return null;
  }
}

class _Reg {
  _Reg(this.id, this.onScan, this.active);
  final int id;
  ValueChanged<String> onScan;
  bool Function() active;
}

class BarcodeScanner {
  BarcodeScanner._();

  static final List<_Reg> _stack = [];
  static int _seq = 0;
  static bool _installed = false;
  static ScanBuffer _buffer = ScanBuffer();
  static final Stopwatch _sw = Stopwatch()..start();
  static KeyEvent? _swallow;

  /// ساعةٌ للاختبار بدل وقت الحدث.
  @visibleForTesting
  static Duration Function()? debugClock;

  @visibleForTesting
  static int get debugRegistrations => _stack.length;

  @visibleForTesting
  static void debugReset() {
    if (_installed) HardwareKeyboard.instance.removeHandler(_handle);
    _installed = false;
    _stack.clear();
    _buffer = ScanBuffer();
    _swallow = null;
    debugClock = null;
  }

  static int register(ValueChanged<String> onScan, bool Function() active) {
    final id = ++_seq;
    _stack.add(_Reg(id, onScan, active));
    if (!_installed) {
      HardwareKeyboard.instance.addHandler(_handle);
      _installed = true;
    }
    return id;
  }

  static void unregister(int id) {
    _stack.removeWhere((r) => r.id == id);
    if (_stack.isEmpty && _installed) {
      HardwareKeyboard.instance.removeHandler(_handle);
      _installed = false;
      _buffer = ScanBuffer();
    }
  }

  /// Enter الذي أكمل قراءةً — شجرة التركيز لا تعمل به (لا يضغط زرّاً مركَّزاً).
  static bool swallows(KeyEvent e) => e is KeyDownEvent && identical(e, _swallow);

  static bool _handle(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final hk = HardwareKeyboard.instance;
    if (hk.isControlPressed || hk.isMetaPressed || hk.isAltPressed) return false;
    final k = e.logicalKey;
    final enter = k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;
    final modifier = k == LogicalKeyboardKey.shiftLeft || k == LogicalKeyboardKey.shiftRight || k == LogicalKeyboardKey.capsLock;
    final at = debugClock?.call() ?? (e.timeStamp > Duration.zero ? e.timeStamp : _sw.elapsed);
    final code = _buffer.feed(char: enter ? null : e.character, enter: enter, modifier: modifier, at: at);
    if (code == null) return false;
    _Reg? target;
    for (final r in _stack.reversed) {
      if (r.active()) {
        target = r;
        break;
      }
    }
    if (target == null) return false;
    _swallow = e;
    _scrubFocused(code);
    target.onScan(code);
    return true;
  }

  /// يمسح [code] من الخانة المركَّزة إن كتبه القارئ فيها — والكتابة تصل الخانة برسائل مستقلّة قد تتأخّر عن Enter ⇒ مرّةً أخرى
  /// بعد لحظة إن لم تكتمل بعد.
  static void _scrubFocused(String code) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    final ctrl = ctx?.findAncestorStateOfType<EditableTextState>()?.widget.controller;
    if (ctrl == null) return;
    bool scrub() {
      final t = ctrl.text;
      if (!t.endsWith(code)) return false;
      final n = t.substring(0, t.length - code.length);
      ctrl.value = TextEditingValue(text: n, selection: TextSelection.collapsed(offset: n.length));
      return true;
    }

    if (scrub()) return;
    Timer(const Duration(milliseconds: 150), () {
      try {
        scrub();
      } catch (_) {
        // الخانة أُغلقت (controller مُتلَف) — لا شيء
      }
    });
  }
}

/// يسلّم [onScan] كلّ كودٍ يقرؤه القارئ ما دام [enabled] وشاشته ظاهرةً في الأعلى — آخر من فُعِّل يأخذه وحده.
class BarcodeScanScope extends StatefulWidget {
  const BarcodeScanScope({super.key, required this.onScan, this.enabled = true, required this.child});

  final ValueChanged<String> onScan;
  final bool enabled;
  final Widget child;

  @override
  State<BarcodeScanScope> createState() => _BarcodeScanScopeState();
}

class _BarcodeScanScopeState extends State<BarcodeScanScope> {
  int? _id;

  bool _active() {
    if (!mounted || !widget.enabled) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    return ModalRoute.of(context)?.isCurrent ?? true;
  }

  void _sync() {
    if (widget.enabled && _id == null) {
      _id = BarcodeScanner.register((c) => widget.onScan(c), _active);
    } else if (!widget.enabled && _id != null) {
      BarcodeScanner.unregister(_id!);
      _id = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(BarcodeScanScope old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    if (_id != null) BarcodeScanner.unregister(_id!);
    _id = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (_, e) => BarcodeScanner.swallows(e) ? KeyEventResult.handled : KeyEventResult.ignored,
        child: widget.child,
      );
}
