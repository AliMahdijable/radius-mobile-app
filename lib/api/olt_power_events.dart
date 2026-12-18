import 'package:flutter/foundation.dart';

import 'vsol_olt_api.dart';

/// «انقطاع كهرباء منطقة» (١٨ ديسمبر، بطلب المالك): عدّة مشتركين يطفؤون بسبب الكهرباء (dying-gasp) في اللحظة نفسها — من سبب
/// آخر سقوطٍ ولحظته لكلّ ONT في لقطة اللوحة (هواوي يُبلغهما بالـSNMP). لا أوامر ولا قراءةٌ زائدة.
///
/// حيّاً على أولت المالك (MA5608T): ٢٥ مشتركاً على ستّة منافذ طفؤوا خلال ١٥٨ ثانية (18:38 بغداد — تبديل الوطنيّة) ثمّ عادوا كلّهم؛
/// فالحدث يُجمع على البدالة كلّها لا لكلّ منفذ (الحيّ الواحد على منافذ عدّة). وانقطاعات البيوت المتفرّقة لا تصير حدثاً.
@immutable
class OltPowerEvent {
  const OltPowerEvent({required this.onus, required this.start, required this.end});

  /// مشتركو الحدث بترتيب لحظة سقوطهم.
  final List<VsolOnu> onus;
  final DateTime start, end;

  int get count => onus.length;
  int get offlineNow => onus.where((o) => !o.online).length;

  /// المنطقة بلا كهرباء الآن: نصفهم فأكثر ما زال طافياً (واثنان على الأقلّ) — وإلّا فقد عادت والطافي القليل شأن بيته.
  bool get ongoing => offlineNow >= 2 && offlineNow * 2 >= count;

  /// المنفذ («GPON0/3») ← عدد مشتركيه في الحدث، بترتيب المنافذ.
  Map<String, int> get byPort {
    final m = <String, int>{};
    final sorted = [...onus]..sort((a, b) => a.slot != b.slot ? a.slot.compareTo(b.slot) : a.ponPort.compareTo(b.ponPort));
    for (final o in sorted) {
      final k = '${o.technology.prefix}${o.slot}/${o.ponPort}';
      m[k] = (m[k] ?? 0) + 1;
    }
    return m;
  }
}

class OltPowerEvents {
  OltPowerEvents._();

  /// أقصى فجوةٍ بين سقوطين متتاليين في الحدث الواحد (حيّاً: ٢٥ سقوطاً في ١٥٨ ثانية).
  static const gap = Duration(minutes: 3);

  /// أقصى امتدادٍ للحدث — فلا تتسلسل انقطاعات مساءٍ كاملٍ متفرّقة حدثاً واحداً.
  static const maxSpan = Duration(minutes: 10);

  /// أقلّ عددٍ يُعدّ انقطاع منطقة (اثنان قد يصادفان).
  static const minCount = 3;

  /// الأحداث التي عاد أصحابها تُعدّ ما سقطت في هذه المدّة؛ والطافي الآن يُعدّ مهما قدم سقوطه.
  static const lookback = Duration(hours: 24);

  /// الأحداث الأحدث أوّلاً.
  static List<OltPowerEvent> detect(List<VsolOnu> onus, {DateTime? now}) {
    final t0 = now ?? DateTime.now();
    final downs = [
      for (final o in onus)
        if (o.downCause == 'power' && o.lastDownAt != null && (!o.online || t0.difference(o.lastDownAt!) <= lookback)) o
    ]..sort((a, b) => a.lastDownAt!.compareTo(b.lastDownAt!));
    final out = <OltPowerEvent>[];
    var cur = <VsolOnu>[];
    void flush() {
      if (cur.length >= minCount) {
        out.add(OltPowerEvent(onus: List.unmodifiable(cur), start: cur.first.lastDownAt!, end: cur.last.lastDownAt!));
      }
      cur = <VsolOnu>[];
    }

    for (final o in downs) {
      final t = o.lastDownAt!;
      if (cur.isNotEmpty && (t.difference(cur.last.lastDownAt!) > gap || t.difference(cur.first.lastDownAt!) > maxSpan)) {
        flush();
      }
      cur.add(o);
    }
    flush();
    return out.reversed.toList();
  }
}
