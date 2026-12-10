import '../../models/fiber_network.dart';
import 'fiber_onu.dart';
import 'fiber_outage.dart';
import 'fiber_tree.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نصوص شبكة الألياف — مكانٌ واحد للشاشات والإشعار (فلا يقول الإشعار شيئاً والشاشة غيره).
class FiberText {
  FiberText._();

  /// «جهاز واحد · جهازان · ٣ أجهزة · ١٢ جهازاً» بأرقامٍ لاتينيّة كبقيّة التطبيق.
  static String devices(int n) => n == 1
      ? tl('جهاز واحد')
      : n == 2
          ? tl('جهازان')
          : n >= 3 && n <= 10
              ? tl('{0} أجهزة', [n])
              : tl('{0} جهازاً', [n]);

  static String subscribers(int n) => n == 1
      ? tl('مشترك واحد')
      : n == 2
          ? tl('مشتركان')
          : n >= 3 && n <= 10
              ? tl('{0} مشتركين', [n])
              : tl('{0} مشتركاً', [n]);

  static String ports(int n) => n == 1
      ? tl('منفذ واحد')
      : n == 2
          ? tl('منفذان')
          : n >= 3 && n <= 10
              ? tl('{0} منافذ', [n])
              : tl('{0} منفذاً', [n]);

  /// «منفذ فارغ · منفذان فارغان · 9 منافذ فارغة · 12 منفذاً فارغاً».
  static String freePorts(int n) => n <= 0
      ? tl('بلا منافذ فارغة')
      : n == 1
          ? tl('منفذ فارغ')
          : n == 2
              ? tl('منفذان فارغان')
              : n <= 10
                  ? tl('{0} منافذ فارغة', [n])
                  : tl('{0} منفذاً فارغاً', [n]);

  static String boxes(int n) => n == 1
      ? tl('صندوق واحد')
      : n == 2
          ? tl('صندوقان')
          : n >= 3 && n <= 10
              ? tl('{0} صناديق', [n])
              : tl('{0} صندوقاً', [n]);

  /// «14:20» لليوم، و«أمس 14:20»، وإلّا «26/10 14:20».
  static String when(DateTime t, {DateTime? now}) {
    final l = t.toLocal();
    final n = (now ?? DateTime.now()).toLocal();
    final day = DateTime(l.year, l.month, l.day);
    final today = DateTime(n.year, n.month, n.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return clock(t);
    if (diff == 1) return tl('أمس {0}', [clock(t)]);
    return '${l.day}/${l.month} ${clock(t)}';
  }

  static String clock(DateTime t, {bool seconds = false}) {
    final l = t.toLocal();
    String p(int n) => n.toString().padLeft(2, '0');
    return seconds ? '${p(l.hour)}:${p(l.minute)}:${p(l.second)}' : '${p(l.hour)}:${p(l.minute)}';
  }

  /// «٤٥ ثانية · ٢٣ دقيقة · ساعة و١٠ دقائق · ٣ أيّام».
  static String duration(Duration d) {
    if (d.inSeconds < 60) {
      final s = d.inSeconds < 1 ? 1 : d.inSeconds;
      return s <= 10 && s >= 3 ? tl('{0} ثوانٍ', [s]) : (s == 1 ? tl('ثانية') : (s == 2 ? tl('ثانيتين') : tl('{0} ثانية', [s])));
    }
    if (d.inMinutes < 60) return _minutes(d.inMinutes);
    if (d.inHours < 24) {
      final h = d.inHours;
      final m = d.inMinutes % 60;
      final hs = h == 1 ? tl('ساعة') : (h == 2 ? tl('ساعتين') : (h <= 10 ? tl('{0} ساعات', [h]) : tl('{0} ساعة', [h])));
      return m == 0 ? hs : tl('{0} و{1}', [hs, _minutes(m)]);
    }
    final days = d.inDays;
    return days == 1 ? tl('يوم') : (days == 2 ? tl('يومين') : (days <= 10 ? tl('{0} أيّام', [days]) : tl('{0} يوماً', [days])));
  }

  static String _minutes(int m) => m == 1 ? tl('دقيقة') : (m == 2 ? tl('دقيقتين') : (m <= 10 ? tl('{0} دقائق', [m]) : tl('{0} دقيقة', [m])));

  static String verdict(FiberEventKind k) => switch (k) {
        FiberEventKind.cut => tl('على الأغلب قطع بالليف'),
        FiberEventKind.power => tl('انطفاء كهرباء بالمنطقة'),
        FiberEventKind.mixed => tl('قطع ليف وانطفاء كهرباء معاً'),
        FiberEventKind.unknown => tl('انقطاعٌ جماعيّ'),
      };

  static String _boxName(FiberLayout l, int? id) => id == null ? '' : (l.boxes[id]?.name ?? tl('الصندوق'));

  /// عنوان العطل: «عطل · صندوق 3-أ» · «عطل · PON 3 كلّه» · «٥ أجهزة انقطعت معاً · PON 3».
  static String outageTitle({
    required FiberEventScope scope,
    required String pon,
    required int count,
    int? boxId,
    required FiberLayout layout,
  }) =>
      switch (scope) {
        FiberEventScope.box || FiberEventScope.splitter => tl('عطل · {0}', [_boxName(layout, boxId)]),
        FiberEventScope.pon => tl('عطل · {0} كلّه', [fiberPonDisplay(pon)]),
        FiberEventScope.group => tl('{0} انقطعت معاً · {1}', [devices(count), fiberPonDisplay(pon)]),
      };

  /// أين القطع، بجملةٍ واحدة.
  static String outageWhere({
    required FiberEventScope scope,
    required FiberEventKind kind,
    int? boxId,
    required FiberLayout layout,
    FiberPonTree? tree,
  }) {
    if (kind == FiberEventKind.power) return tl('الأجهزة انطفأت لانقطاع الكهرباء — لا يحتاج فنّياً');
    switch (scope) {
      case FiberEventScope.box:
        final path = tree?.pathTo(boxId ?? 0) ?? const [];
        final parent = path.length >= 2 ? path[path.length - 2].name : tl('المنفذ');
        return tl('بين {0} و{1}', [parent, _boxName(layout, boxId)]);
      case FiberEventScope.splitter:
        return tl('قبل {0} أو فيه', [_boxName(layout, boxId)]);
      case FiberEventScope.pon:
        return tl('بالكيبل الرئيسيّ أو منفذ الأولت');
      case FiberEventScope.group:
        return tl('الصناديق غير محدّدة على هذا المنفذ — رتّبها لتعرف المكان');
    }
  }

  static ({String title, String body}) outagePush(FiberOutage e, FiberLayout l, String oltName) {
    final title = tl('عطل ألياف · {0}', [outageTitle(scope: e.scope, pon: e.pon, count: e.count, boxId: e.boxId, layout: l)]);
    final body = '${devices(e.count)} انقطعت معاً على ${fiberPonDisplay(e.pon)} ($oltName) — ${verdict(e.kind)}';
    return (title: _cap(title, 120), body: _cap(body, 240));
  }

  static ({String title, String body}) backPush(FiberEventRecord e, FiberLayout l, String oltName) {
    final where = outageTitle(scope: e.scope, pon: e.pon, count: e.onuKeys.length, boxId: e.boxId, layout: l)
        .replaceFirst('عطل · ', '');
    final dur = e.endedAt == null ? '' : tl(' بعد {0}', [duration(e.endedAt!.difference(e.startedAt))]);
    return (
      title: _cap(tl('عاد الإنترنت · {0}', [where]), 120),
      body: _cap(tl('رجعت أجهزة العطل ({0}) على {1} ({2}){3}', [devices(e.onuKeys.length), fiberPonDisplay(e.pon), oltName, dur]), 240),
    );
  }

  static String _cap(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1)}…';

  /// يوزرات المشتركين المربوطين بهذه الأجهزة (بهويّتها إن عُرفت الآن).
  static List<String> linkedUsers(FiberLayout layout, int oltId, Iterable<String> keys, Iterable<FiberOnuLive> live) {
    final byKey = {for (final o in live) o.key: o};
    final out = <String>{};
    for (final k in keys) {
      final o = byKey[k];
      final rec = layout.recordFor(oltId, k, o?.ident);
      final u = rec?.username;
      if (u != null && u.isNotEmpty) out.add(u);
    }
    return out.toList()..sort();
  }
}
