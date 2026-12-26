import 'dart:async';

/// طريق شاشةٍ إلى الراوتر (جلسةٌ واحدة): يُفتح عند أوّل طلب، يُعاد فتحه إن أُسقط (قراءةٌ تعذّرت أو اتّصالٌ انقطع)، وطلبان معاً
/// يفتحان طريقاً واحداً لا اثنين — الثاني كان يبقى مفتوحاً على الراوتر بلا مَن يغلقه. شاشةٌ أُغلقت والطريق يُفتح ⇒ يُغلق حال وصوله.
class RouterLink<T> {
  RouterLink({required Future<T> Function() open, required Future<void> Function(T) close, required bool Function() alive})
      : _open = open,
        _close = close,
        _alive = alive;

  final Future<T> Function() _open;
  final Future<void> Function(T) _close;

  /// هل الشاشة ما زالت قائمة (`mounted`)؟
  final bool Function() _alive;

  T? _session;
  Future<T>? _opening;

  bool get isOpen => _session != null;

  /// الطريق القائم، أو يُفتح.
  Future<T> get() {
    final s = _session;
    if (s != null) return Future.value(s);
    return _opening ??= () async {
      try {
        final x = await _open();
        if (!_alive()) {
          unawaited(_close(x));
          throw StateError('closed');
        }
        return _session = x;
      } finally {
        _opening = null;
      }
    }();
  }

  /// يُسقط الطريق القائم ويغلقه — الطلب التالي يفتح غيره.
  void drop() {
    final s = _session;
    _session = null;
    if (s != null) unawaited(_close(s));
  }
}
