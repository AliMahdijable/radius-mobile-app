import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../models/network_device.dart';
import '../../../models/tower_layout.dart';
import '../../../services/devices_check.dart';
import '../../../theme/colors.dart';
import '../widgets/_grade.dart';
import 'tower_logic.dart' show naturalCompare;
import '../device_vitals.dart' show PortTraffic;
import 'tower_reading.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الترابط» بين الأبراج (المالك ١١ نوفمبر: «برج a منطي ٣ لنكات ماستر والابراج الفرعي سليف وياه… يظهر رسم البرج بشكل مصغر حتى
/// يكفي للهاتف ان اكو برج رئيسي وموزع ويبين سير الترفك من الرئيسي للفرعيات»).
///
/// هذا الملفّ منطقٌ نقيّ (مختبَر بلا واجهة): من الأبراج (المناطق) واللنكات بين أجهزتها ⇒ من الرئيسيّ ومن الفرعيّ وبأيّ مستوى،
/// ومكان كلّ برجٍ على رسمٍ بعرض الهاتف، وسير الترافيك وحال كلّ وصلة من قراءات طرفيها، واقتراح الوصلات ممّا تقوله الأجهزة.

/// برجٌ في الرسم — منطقةٌ من مناطق الأجهزة ([id] = رقمها، و0 لأجهزةٍ بلا منطقة).
@immutable
class TopoTower {
  const TopoTower({required this.id, required this.name, this.color, this.devices = 0, this.answering = 0});

  final int id;
  final String name;

  /// `#RRGGBB` لون المنطقة إن اختاره الوكيل.
  final String? color;
  final int devices;

  /// ما يردّ من أجهزته الآن.
  final int answering;
}

/// وصلةٌ بين برجين: كلّ لنكاتهما بهذا الاتّجاه معاً ([from] الرئيسيّ ⇐ [to] الفرعيّ).
@immutable
class TopoEdge {
  const TopoEdge({required this.from, required this.to, required this.links, this.tree = true});

  final int from;
  final int to;
  final List<TowerLink> links;

  /// وصلة الشجرة (منها عُرف مستوى [to])؛ غيرها وصلةٌ إضافيّة لبرجٍ عُرف مستواه (مسارٌ ثانٍ أو حلقة) — تُرسم متقطّعة.
  final bool tree;

  /// كلّ ما بين البرجين كيابل ضوئيّة (لا لنك لاسلكيّ بينها) — تُرسم خطّاً متّصلاً لا شرطات.
  bool get fiber => links.isNotEmpty && links.every((l) => l.isFiber);
}

@immutable
class TopoNode {
  const TopoNode({required this.tower, required this.level, required this.root});

  final TopoTower tower;

  /// 0 = رئيسيّ، 1 = فرعيّ منه، 2 = فرعُ الفرعيّ…
  final int level;

  /// رأس شجرة (لا لنك يدخله).
  final bool root;
}

/// الرسم مرتّباً: صفوفٌ من الأعلى (الرئيسيّ) للأسفل، ثمّ الأبراج غير المربوطة.
@immutable
class TowerTopology {
  const TowerTopology({required this.rows, required this.loose, required this.edges, required this.broken});

  /// صفوف الرسم: كلّ مستوى صفٌّ أو أكثر (يُلفّ حين يزيد عن [build] `maxPerRow`).
  final List<List<TopoNode>> rows;

  /// أبراجٌ بلا أيّ لنك.
  final List<TopoTower> loose;
  final List<TopoEdge> edges;

  /// لنكاتٌ لا تُرسم: أحد جهازيها ليس بين الأجهزة، أو الجهازان صارا في البرج نفسه (نُقل أحدهما).
  final List<TowerLink> broken;

  bool get isEmpty => rows.isEmpty && loose.isEmpty;
  bool get hasLinks => edges.isNotEmpty;

  /// دور البرج [towerId] على الرسم.
  TopoRole roleOf(int towerId) {
    for (final n in nodes) {
      if (n.tower.id != towerId) continue;
      if (n.root) return TopoRole.main;
      return edges.any((e) => e.from == towerId) ? TopoRole.relay : TopoRole.sub;
    }
    return TopoRole.loose;
  }

  Iterable<TopoNode> get nodes => rows.expand((r) => r);

  /// [towerOfDevice]: برج كلّ جهاز (منطقته، و0 بلا منطقة). مستوى يزيد عن [maxPerRow] يُلفّ صفوفاً — وعندها كلّ الصفوف
  /// بـ[wrapPerRow] برجاً على الأكثر (أعمدة الشبكة: بينها ممرّات تنزل فيها الوصلات للصفوف التالية — [TopoLayout]).
  static TowerTopology build({
    required List<TopoTower> towers,
    required Map<int, int> towerOfDevice,
    required List<TowerLink> links,
    int maxPerRow = 4,
    int? wrapPerRow,
  }) {
    final byId = {for (final t in towers) t.id: t};
    final broken = <TowerLink>[];
    // الوصلات مجمّعةً بالاتّجاه
    final grouped = <(int, int), List<TowerLink>>{};
    for (final l in links) {
      final a = towerOfDevice[l.aDeviceId];
      final b = towerOfDevice[l.bDeviceId];
      if (a == null || b == null || a == b || !byId.containsKey(a) || !byId.containsKey(b)) {
        broken.add(l);
        continue;
      }
      grouped.putIfAbsent((a, b), () => []).add(l);
    }
    final out = <int, List<int>>{};
    final indeg = <int, int>{};
    for (final k in grouped.keys) {
      out.putIfAbsent(k.$1, () => []).add(k.$2);
      indeg[k.$2] = (indeg[k.$2] ?? 0) + 1;
      indeg.putIfAbsent(k.$1, () => 0);
    }
    final linked = indeg.keys.toSet();
    int byName(int x, int y) => naturalCompare(byId[x]!.name, byId[y]!.name);
    for (final v in out.values) {
      v.sort(byName);
    }

    final level = <int, int>{};
    final parentOrder = <int, int>{};
    final roots = <int>{};
    final treeEdges = <(int, int)>{};
    void bfs(List<int> starts) {
      var frontier = starts;
      for (final s in starts) {
        level[s] = 0;
        roots.add(s);
      }
      while (frontier.isNotEmpty) {
        final next = <int>[];
        for (final u in frontier) {
          for (final v in out[u] ?? const <int>[]) {
            if (level.containsKey(v)) continue;
            level[v] = level[u]! + 1;
            parentOrder[v] = parentOrder.length;
            treeEdges.add((u, v));
            next.add(v);
          }
        }
        frontier = next;
      }
    }

    bfs(linked.where((t) => indeg[t] == 0).toList()..sort(byName));
    // حلقةٌ بلا رأس: الأكثر تفرّعاً رأسُها
    while (level.length < linked.length) {
      final rest = linked.where((t) => !level.containsKey(t)).toList()
        ..sort((x, y) {
          final d = (out[y]?.length ?? 0) - (out[x]?.length ?? 0);
          return d != 0 ? d : byName(x, y);
        });
      bfs([rest.first]);
    }

    final maxLevel = level.values.fold<int>(-1, math.max);
    final rows = <List<TopoNode>>[];
    final perLevel = <int, int>{};
    for (final lv in level.values) {
      perLevel[lv] = (perLevel[lv] ?? 0) + 1;
    }
    final wraps = perLevel.values.any((n) => n > math.max(1, maxPerRow));
    final per = math.max(1, wraps ? math.min(maxPerRow, wrapPerRow ?? maxPerRow) : maxPerRow);
    for (var lv = 0; lv <= maxLevel; lv++) {
      final ids = level.entries.where((e) => e.value == lv).map((e) => e.key).toList()
        ..sort((x, y) {
          // أبناء الأب الواحد متجاورون وبترتيب آبائهم
          final px = parentOrder[x] ?? -1;
          final py = parentOrder[y] ?? -1;
          if (lv > 0 && px != py) return px - py;
          return byName(x, y);
        });
      for (var i = 0; i < ids.length; i += per) {
        rows.add([
          for (final id in ids.sublist(i, math.min(ids.length, i + per)))
            TopoNode(tower: byId[id]!, level: lv, root: roots.contains(id)),
        ]);
      }
    }
    final edges = [
      for (final e in grouped.entries)
        TopoEdge(from: e.key.$1, to: e.key.$2, links: List.unmodifiable(e.value), tree: treeEdges.contains(e.key)),
    ]..sort((x, y) {
        final d = byName(x.from, y.from);
        return d != 0 ? d : byName(x.to, y.to);
      });
    final loose = towers.where((t) => !linked.contains(t.id)).toList()..sort((x, y) => naturalCompare(x.name, y.name));
    return TowerTopology(rows: rows, loose: loose, edges: edges, broken: broken);
  }
}

/// دور البرج على الرسم — المالك: «يظهر… ان اكو برج رئيسي وموزع».
enum TopoRole {
  /// رأس الشبكة: لا لنك يدخله.
  main,

  /// يدخله لنك ويخرج منه لنك لبرجٍ آخر.
  relay,

  /// طرفٌ: يدخله لنك ولا يخرج منه.
  sub,

  /// بلا لنك.
  loose,
}

/// نصوص «الترابط» (بتمييز العدد العربيّ).
class TopoText {
  TopoText._();

  static String towers(int n) => n == 0 ? tl('لا أبراج') : arCount(n, one: tl('برج واحد'), two: tl('برجان'), few: tl('أبراج'), many: tl('برجاً'));
  static String links(int n) => n == 0 ? tl('لا لنكات') : arCount(n, one: tl('لنك واحد'), two: tl('لنكان'), few: tl('لنكات'), many: tl('لنكاً'));
  static String cables(int n) => n == 0 ? tl('لا كيابل') : arCount(n, one: tl('كيبل واحد'), two: tl('كيبلان'), few: tl('كيابل'), many: tl('كيبلاً'));

  /// «إلى برج واحد» · «إلى برجين» · «إلى 4 أبراج» — المجرور بعد «إلى» (المثنّى بالياء).
  static String toTowers(int n) => n == 2 ? tl('إلى برجين') : tl('إلى {0}', [towers(n)]);

  /// «3 لنكات» · «كيبلان» · «3 لنكات · كيبل واحد» — كلّ نوعٍ باسمه، وبلا كيابل كما كان.
  static String linkCounts({required int radio, required int fiber}) =>
      fiber == 0 ? links(radio) : (radio == 0 ? cables(fiber) : '${links(radio)} · ${cables(fiber)}');
  static String devices(int n) => n == 0 ? tl('بلا أجهزة') : arCount(n, one: tl('جهاز واحد'), two: tl('جهازان'), few: tl('أجهزة'), many: tl('جهازاً'));

  static String role(TopoRole r) => switch (r) {
        TopoRole.main => tl('رئيسي'),
        TopoRole.relay => tl('موزّع'),
        TopoRole.sub => tl('فرعي'),
        TopoRole.loose => tl('غير مربوط'),
      };

  /// كلمة الحال — كلمات بطاقة اللنك في برجه نفسها.
  static String state(LinkState s) => switch (s) {
        LinkState.ok => tl('ممتاز'),
        LinkState.fair => tl('متوسّط'),
        LinkState.weak => tl('ضعيف'),
        LinkState.down => tl('واقع'),
        LinkState.unknown => tl('لم يُقرأ'),
      };

  /// كلمة حال الوصلة بنوعها: اللنك اللاسلكيّ بدرجة إشارته (ممتاز/متوسّط/ضعيف)، والكيبل الضوئيّ بما يقوله منفذه — «يعمل»،
  /// أو سبب الانتباه نفسه (ضوءٌ ضعيف · half-duplex · سرعةٌ واطية). للكيبل لا «ممتاز»: ضوؤه قد لا يقرؤه الجهاز أصلاً.
  static String stateOf(LinkFlow f) {
    if (!f.fiber) return state(f.state);
    return switch (f.state) {
      LinkState.ok => tl('يعمل'),
      LinkState.fair || LinkState.weak => f.light != null && f.light! < LinkFlow.fairLight
          ? (f.light! < LinkFlow.weakLight ? tl('ضوء ضعيف جدّاً') : tl('ضوء ضعيف'))
          : (f.halfDuplex ? 'half-duplex' : tl('سرعة منخفضة')),
      LinkState.down => tl('واقع'),
      LinkState.unknown => switch (f.portIssue) {
          FiberPortIssue.unset => tl('بلا منفذ'),
          FiberPortIssue.missing => tl('المنفذ غير موجود'),
          null => tl('لم يُقرأ'),
        },
    };
  }

  /// «10G» · «1G» · «100M» من نصّ الجهاز («10Gbps» · «1000M») — وما لا يُفهم كما هو.
  static String speed(String? raw) {
    final mb = DevicesCheck.mbpsOf(raw);
    return mb == null ? (raw == null || raw.trim().isEmpty ? '—' : raw.trim()) : DevicesCheck.fmtMbps(mb);
  }

  /// «-7.1 dBm» · «—».
  static String light(double? dbm) => dbm == null ? '—' : '${dbm.toStringAsFixed(1)} dBm';

  /// «ضوء -7.1 dBm» — الرقم معزولٌ اتّجاهيّاً: بعد كلمةٍ عربيّة تنقلب إشارته السالبة لآخره («7.1-») بلا عزل.
  static String lightFact(double? dbm) => tl('ضوء {0}', [iso(light(dbm))]);

  /// سطر أرقام الوصلة تحت اسمها: اللنك «−52 dBm · CCQ 98٪»، والكيبل «10G · ضوء −7.1 dBm» — فارغ إن لم يُقرأ منها شيء.
  static List<String> facts(LinkFlow f) => f.fiber
      ? [
          if (f.linkSpeed != null) speed(f.linkSpeed),
          if (f.light != null) lightFact(f.light),
        ]
      : [
          if (f.signal != null) '${f.signal} dBm',
          if (f.ccq != null) tl('CCQ {0}٪', [f.ccq]),
        ];
}

/// منفذ الكيبل عند طرفٍ يُعرف بما يعبر الطرف الآخر: الكيبل واحد، فما يرسله منفذٌ يستقبله المنفذ المقابل، والعكس. فحين يُعرف
/// منفذ أحد الطرفين وما يعبره، منفذ الطرف الآخر هو الذي يعبره المقدار نفسه **بالاتّجاهين** معكوسَين.
///
/// تلميحٌ للمنتقي لا اختيارٌ عن الوكيل: يُعلَّم المنفذ إن طابق **واحدٌ بعينه**، والقراءتان متقاربتا اللحظة.
class FiberPortMatch {
  FiberPortMatch._();

  /// أدنى ما يُحكم به (تحته المنافذ الخاملة كلّها تتشابه)، وأقصى فرقٍ نسبيّ بين الطرفين (عدّادان بلحظتين)، وأقصى ما بين
  /// لحظتَي القراءتين (أبعد منه تغيّر ما يعبر فلا يُقارن).
  static const minBps = 2000000;
  static const tolerance = 0.15;
  static const maxSkew = Duration(seconds: 90);

  /// اتّجاهٌ واحد: 1 يطابق · 0 لا يُحكم به (لم يُقرأ عند أحدهما، أو خاملٌ عند الاثنين) · -1 يخالف.
  static int _direction(int? sent, int? received) {
    if (sent == null || received == null) return 0;
    final hi = math.max(sent, received);
    if (hi < minBps) return 0;
    return (sent - received).abs() <= hi * tolerance ? 1 : -1;
  }

  /// اسم المنفذ من [ports] (منافذ هذا الطرف) الذي يطابق [peer] (منفذ الطرف الآخر) — null إن لم يطابق واحدٌ بعينه، أو كان
  /// منفذ الطرف الآخر طافياً أو خاملاً، أو تباعدت القراءتان ([skew] = ما بين لحظتيهما).
  static String? find(Iterable<PortTraffic> ports, PortTraffic? peer, {Duration skew = Duration.zero}) {
    if (peer == null || !peer.up || skew.abs() > maxSkew) return null;
    String? hit;
    for (final p in ports) {
      if (!p.up) continue;
      final out = _direction(p.txBps, peer.rxBps);
      final back = _direction(p.rxBps, peer.txBps);
      if (out < 0 || back < 0 || out + back == 0) continue; // اتّجاهٌ يخالف، أو لا اتّجاه يُحكم به
      if (hit != null) return null; // منفذان يطابقان (كيبلان متوازيان مثلاً) — لا تخمين
      hit = p.name;
    }
    return hit;
  }
}

/// لمَ لا يُقرأ كيبلٌ وجهازاه يردّان.
enum FiberPortIssue {
  /// لم يُحدَّد منفذه عند أيٍّ من الطرفين — لا يُعرف أيّ منفذٍ يُقرأ.
  unset,

  /// المنفذ المحدَّد ليس بين منافذ الجهاز كما قُرئت (غُيّر اسمه أو أُزيل).
  missing,
}

/// مسار وصلةٍ على الرسم: من [from] إلى [to] مباشرةً، أو عبر ممرٍّ عموديّ ([channelX] من [channelTop] إلى [channelBottom])
/// حين يفصل الطرفين صفٌّ أو أكثر — فتنزل الوصلة **بين** أبراج الصفوف الوسطى لا من خلفها.
@immutable
class TopoRoute {
  const TopoRoute({required this.from, required this.to, this.channelX, this.channelTop, this.channelBottom});

  final Offset from;
  final Offset to;
  final double? channelX;
  final double? channelTop;
  final double? channelBottom;

  bool get viaChannel => channelX != null;

  /// من أسفل الرئيسيّ لأعلى الفرعيّ (تاركةً [pillRoom] لحبّة السرعة)، ومن الجانب للجانب حين يتجاوران في صفّ، ومن الأعلى
  /// للأسفل حين يكون الفرعيّ فوق (وصلةٌ راجعة).
  /// [startRoom] مكان حبّةٍ تحت الرئيسيّ (٢٠ ديسمبر: برجٌ يغذّيه أكثر من برج — حبّة كلّ وصلةٍ تحت مصدرها).
  static TopoRoute direct(Rect a, Rect b, {double pillRoom = 0, double startRoom = 0}) {
    if (b.top >= a.bottom - 1) {
      return TopoRoute(from: Offset(a.center.dx, a.bottom + startRoom), to: Offset(b.center.dx, b.top - pillRoom));
    }
    if (b.bottom <= a.top + 1) return TopoRoute(from: a.topCenter, to: b.bottomCenter);
    return b.center.dx >= a.center.dx
        ? TopoRoute(from: Offset(a.right, a.top + a.height * 0.3), to: Offset(b.left, b.top + b.height * 0.3))
        : TopoRoute(from: Offset(a.left, a.top + a.height * 0.3), to: Offset(b.right, b.top + b.height * 0.3));
  }

  @override
  bool operator ==(Object other) =>
      other is TopoRoute &&
      other.from == from &&
      other.to == to &&
      other.channelX == channelX &&
      other.channelTop == channelTop &&
      other.channelBottom == channelBottom;

  @override
  int get hashCode => Object.hash(from, to, channelX, channelTop, channelBottom);
}

/// أماكن الأبراج على الرسم بعرضٍ معلوم — الهاتف أوّلاً: الصفّ يتوزّع على العرض، والعمود للأسفل.
///
/// مستوى أكثر من عرض الهاتف يُلفّ صفوفاً ([TowerTopology.build])، ووصلةُ برجٍ في صفٍّ أبعد من التالي كانت تمرّ خلف أبراج
/// الصفّ الأوسط فتبدو خارجةً منها (برجٌ فرعيّ يغذّي فرعيّاً — وهو لا يغذّيه). فالصفوف التي تمرّ بها وصلاتٌ كهذه (أو تنتهي
/// عندها) تُرصّ على **أعمدة شبكة** ثابتة ([slot])، والوصلة تنزل في الممرّ بين عمودين ([routeOf]).
@immutable
class TopoLayout {
  const TopoLayout({
    required this.centers,
    required this.size,
    required this.nodeSize,
    this.looseTop,
    this.rowOf = const {},
    this.rowTops = const [],
    this.pillRoom = const {},
    this.slot,
    this.rtl = false,
  });

  /// مركز رمز كلّ برج (بمعرّفه).
  final Map<int, Offset> centers;
  final Size size;
  final Size nodeSize;

  /// أعلى صفّ «غير المربوطة» (لعنوانه) — null بلا أبراجٍ غير مربوطة أو حين لا شيء غيرها.
  final double? looseTop;

  /// صفّ كلّ برجٍ مربوط، وأعلى كلّ صفّ.
  final Map<int, int> rowOf;
  final List<double> rowTops;

  /// أقصى عرضٍ لحبّة السرعة فوق كلّ برج: لا تتراكب مع حبّة جاره، وعلى الشبكة تترك الممرّ خالياً.
  final Map<int, double> pillRoom;

  /// عرض عمود الشبكة حين تُلفّ المستويات — null: لا وصلة تتخطّى صفّاً.
  final double? slot;
  final bool rtl;

  static const pillWidest = 86.0;

  double pillMaxFor(int towerId) => pillRoom[towerId] ?? pillWidest;

  static const nodeW = 80.0;
  static const nodeH = 100.0;
  static const rowGap = 78.0;
  static const pad = 10.0;

  /// ارتفاع سطر عنوان «غير مربوطة» فوق صفّها، والمسافة بين صفوفها.
  static const looseTitle = 26.0;
  static const looseGap = 14.0;

  /// أقصى عرضٍ للرسم (الحاسبة واللوح) — أوسع منه تتباعد الأبراج بلا معنى.
  static const maxWidth = 640.0;

  /// عرض الممرّ بين عمودين — يسع خطّ الوصلة وهالته.
  static const channel = 12.0;

  /// كم برجاً يسع الصفّ بهذا العرض (٣٦٠ ⇒ ٤).
  static int perRow(double width) => math.max(2, ((width - 2 * pad) / (nodeW + 4)).floor());

  /// كم عموداً حين تُلفّ المستويات: بين كلّ عمودين ممرٌّ ([channel]) (٣٦٠ ⇒ ٣).
  static int perGrid(double width) => math.max(2, ((width - 2 * pad) / (nodeW + channel)).floor());

  /// [rtl]: الأوّل يميناً (ترتيب القراءة بالعربيّ).
  ///
  /// **شجرةٌ مرتّبة أوّلاً** ([_tidy]) حين تسع أوراقُها الشاشة؛ وإلّا الصفوف الموزّعة على العرض مع اللفّ والممرّات.
  static TopoLayout compute(TowerTopology t, double width, {bool rtl = false}) =>
      _tidy(t, width, rtl: rtl) ?? _rowsLayout(t, width, rtl: rtl);

  /// الشجرة المرتّبة (المالك ١٦ نوفمبر: «وضع الترابط حسّن تصميمه، صاير بالعرض»): كان كلّ صفٍّ يتوزّع على العرض وحده، فبرجٌ
  /// فرعيٌّ لموزّعٍ في الطرف يقف في وسط الشاشة وتعبر إليه وصلةٌ مائلةٌ طويلة. الآن كلّ ورقةٍ عمودٌ، والبرج فوق منتصف أبنائه،
  /// والسلسلة (موزّعٌ بفرعيٍّ واحد) عموديّةٌ تحت أبيها — فالفرع يتدلّى من برجه.
  ///
  /// null ⇒ لا تسعها الشاشة (أوراقٌ أكثر من [perRow]) أو لا وصلات: الترتيب بالصفوف ([_rowsLayout]) كما كان.
  static TopoLayout? _tidy(TowerTopology t, double width, {bool rtl = false}) {
    if (t.rows.isEmpty) return null;
    final order = <int, int>{};
    final levelOf = <int, int>{};
    final roots = <int>[];
    for (final n in t.nodes) {
      order[n.tower.id] = order.length;
      levelOf[n.tower.id] = n.level;
      if (n.root) roots.add(n.tower.id);
    }
    final children = <int, List<int>>{};
    for (final e in t.edges) {
      if (!e.tree || !order.containsKey(e.from) || !order.containsKey(e.to)) continue;
      (children[e.from] ??= []).add(e.to);
    }
    for (final c in children.values) {
      c.sort((a, b) => order[a]! - order[b]!);
    }
    final leaves = <int, int>{};
    int leavesOf(int id) {
      final known = leaves[id];
      if (known != null) return known;
      final sum = (children[id] ?? const <int>[]).fold<int>(0, (s, c) => s + leavesOf(c));
      return leaves[id] = sum < 1 ? 1 : sum;
    }
    final total = roots.fold<int>(0, (s, r) => s + leavesOf(r));
    // كلّ برجٍ مربوط داخل الشجرة (لا برجٌ بلا أبٍ ولا رأس) — وإلّا الصفوف
    var counted = 0;
    void count(int id) {
      counted++;
      for (final c in children[id] ?? const <int>[]) {
        count(c);
      }
    }
    for (final r in roots) {
      count(r);
    }
    if (counted != order.length || total > perRow(width)) return null;

    final usable = width - 2 * pad;
    final slot = usable / total;
    final xs = <int, double>{};
    // يملأ أعمدة [first..] بالأوراق تحت [id] ويضع [id] فوق منتصف أبنائه
    double placeX(int id, int first) {
      final kids = children[id] ?? const <int>[];
      if (kids.isEmpty) return xs[id] = pad + slot * (first + 0.5);
      var at = first;
      final kx = <double>[];
      for (final c in kids) {
        kx.add(placeX(c, at));
        at += leavesOf(c);
      }
      return xs[id] = (kx.first + kx.last) / 2;
    }

    var at = 0;
    for (final r in roots) {
      placeX(r, at);
      at += leavesOf(r);
    }

    final maxLevel = levelOf.values.fold<int>(0, math.max);
    final rowTops = <double>[for (var lv = 0; lv <= maxLevel; lv++) pad + lv * (nodeH + rowGap)];
    final centers = <int, Offset>{};
    final rowOf = <int, int>{};
    final pillRoom = <int, double>{};
    for (final e in xs.entries) {
      final lv = levelOf[e.key]!;
      final x = e.value;
      centers[e.key] = Offset(rtl ? width - x : x, rowTops[lv] + nodeH / 2);
      rowOf[e.key] = lv;
      // جارا الصفّ لا يقتربان أقلّ من عمود — والحبّة لا تتجاوزه
      pillRoom[e.key] = math.min(pillWidest, slot - 4);
    }
    var y = rowTops.last + nodeH / 2 + nodeH + rowGap;
    var lastGap = rowGap;
    double? looseTop;
    if (t.loose.isNotEmpty) {
      final per = perRow(width);
      looseTop = y - nodeH / 2 - looseTitle;
      for (var i = 0; i < t.loose.length; i += per) {
        final ids = [for (final x in t.loose.sublist(i, math.min(t.loose.length, i + per))) x.id];
        for (var k = 0; k < ids.length; k++) {
          final x = pad + usable * (k + 0.5) / ids.length;
          centers[ids[k]] = Offset(rtl ? width - x : x, y);
          pillRoom[ids[k]] = math.min(pillWidest, usable / ids.length - 4);
        }
        y += nodeH + (lastGap = looseGap);
      }
    }
    final height = y - lastGap - nodeH / 2 + pad;
    return TopoLayout(
      centers: centers,
      size: Size(width, height),
      nodeSize: const Size(nodeW, nodeH),
      looseTop: looseTop,
      rowOf: rowOf,
      rowTops: rowTops,
      pillRoom: pillRoom,
      rtl: rtl,
    );
  }

  static TopoLayout _rowsLayout(TowerTopology t, double width, {bool rtl = false}) {
    final centers = <int, Offset>{};
    final usable = width - 2 * pad;
    final rowOf = <int, int>{};
    for (var i = 0; i < t.rows.length; i++) {
      for (final n in t.rows[i]) {
        rowOf[n.tower.id] = i;
      }
    }
    // صفوف الشبكة: كلّ صفٍّ تمرّ به وصلةٌ تتخطّاه أو تنتهي عنده
    final grid = <int>{};
    for (final e in t.edges) {
      if (!e.tree) continue;
      final rp = rowOf[e.from];
      final rc = rowOf[e.to];
      if (rp == null || rc == null || rc <= rp + 1) continue;
      for (var r = rp + 1; r <= rc; r++) {
        grid.add(r);
      }
    }
    final cols = perGrid(width);
    final slot = usable / cols;

    var y = pad + nodeH / 2;
    final rowTops = <double>[];
    final pillRoom = <int, double>{};
    void place(List<int> ids, double gapAfter, {bool onGrid = false}) {
      final k = ids.length;
      final gridded = onGrid && k <= cols;
      for (var i = 0; i < k; i++) {
        // على الشبكة: من أوّل عمود (فالممرّات ثابتة في كلّ الصفوف)؛ وإلّا يتوزّع الصفّ على العرض
        final x = gridded ? pad + slot * (i + 0.5) : pad + usable * (i + 0.5) / k;
        centers[ids[i]] = Offset(rtl ? width - x : x, y);
        pillRoom[ids[i]] = math.min(pillWidest, gridded ? slot - channel : usable / k - 4);
      }
      y += nodeH + gapAfter;
    }

    var lastGap = 0.0;
    for (var i = 0; i < t.rows.length; i++) {
      rowTops.add(y - nodeH / 2);
      place([for (final n in t.rows[i]) n.tower.id], lastGap = rowGap, onGrid: grid.contains(i));
    }
    double? looseTop;
    if (t.loose.isNotEmpty) {
      final per = perRow(width);
      if (t.rows.isNotEmpty) {
        // عنوان «غير مربوطة» يأخذ مكانه فوق صفّها
        looseTop = y - nodeH / 2 - looseTitle;
      }
      for (var i = 0; i < t.loose.length; i += per) {
        // صفوف غير المربوطة متقاربة (لا وصلات بينها)
        place([for (final x in t.loose.sublist(i, math.min(t.loose.length, i + per))) x.id], lastGap = looseGap);
      }
    }
    final height = centers.isEmpty ? 0.0 : y - lastGap - nodeH / 2 + pad;
    return TopoLayout(
      centers: centers,
      size: Size(width, height),
      nodeSize: const Size(nodeW, nodeH),
      looseTop: looseTop,
      rowOf: rowOf,
      rowTops: rowTops,
      pillRoom: pillRoom,
      slot: grid.isEmpty ? null : slot,
      rtl: rtl,
    );
  }

  Rect rectOf(int towerId) {
    final c = centers[towerId]!;
    return Rect.fromCenter(center: c, width: nodeSize.width, height: nodeSize.height);
  }

  /// مسار الوصلة [e]: مباشرٌ لصفٍّ تالٍ (أو لوصلةٍ خارج الشجرة)، وعبر ممرّ عمود الفرعيّ حين يتخطّى صفوفاً.
  /// [pillRoom] مكان حبّة السرعة فوق الفرعيّ (وصلة الشجرة وحدها)، و[startRoom] مكانها تحت الرئيسيّ (أيّ وصلة).
  TopoRoute routeOf(TopoEdge e, {double pillRoom = 0, double startRoom = 0}) {
    final a = rectOf(e.from);
    final b = rectOf(e.to);
    if (!e.tree) return TopoRoute.direct(a, b, startRoom: startRoom);
    final rp = rowOf[e.from];
    final rc = rowOf[e.to];
    final s = slot;
    if (rp == null || rc == null || s == null || rc <= rp + 1) return TopoRoute.direct(a, b, pillRoom: pillRoom, startRoom: startRoom);
    // الممرّ عند حدّ عمود الفرعيّ من جهة أوّل الصفّ — لكلّ عمودٍ ممرّه، فلا تتشارك وصلتان إلّا لعمودٍ واحد
    final x = (b.center.dx + (rtl ? s / 2 : -s / 2)).clamp(pad / 2, size.width - pad / 2);
    return TopoRoute(
      from: Offset(a.center.dx, a.bottom + startRoom),
      to: Offset(b.center.dx, b.top - pillRoom),
      channelX: x,
      channelTop: rowTops[rp + 1] - pillRoom,
      channelBottom: rowTops[rc - 1] + nodeH + 4,
    );
  }
}

/// حال وصلةٍ بين برجين — بألوان القسم نفسها ([Grade]): ما تقوله بطاقة اللنك في برجه يقوله الرسم.
enum LinkState {
  /// تُقرأ وإشارتها وجودتها «ممتاز» (أو لا يعطيهما الطراز).
  ok,

  /// «متوسّط».
  fair,

  /// «ضعيف» — تعمل وتحتاج انتباهاً.
  weak,

  /// أحد طرفيها لا يردّ — بفحصٍ حديثٍ أجريناه نحن، لا بلقطةٍ قديمة.
  down,

  /// لم تُقرأ (بعد، أو خارج شبكتك، أو إعدادات الجهاز) — لا يُقال عنها شيء.
  unknown;

  /// الأسوأ بينهما (الواقع أسوأ الكلّ، والمجهول لا يغلب معلوماً).
  static LinkState worse(LinkState x, LinkState y) {
    const rank = {LinkState.unknown: 0, LinkState.ok: 1, LinkState.fair: 2, LinkState.weak: 3, LinkState.down: 4};
    return rank[x]! >= rank[y]! ? x : y;
  }
}

/// سير الترافيك على لنكٍ واحد وحاله — من قراءة طرفيه.
@immutable
class LinkFlow {
  const LinkFlow({
    this.toSubBps,
    this.toMainBps,
    this.signal,
    this.ccq,
    this.state = LinkState.unknown,
    this.mainDown = false,
    this.subDown = false,
    this.fiber = false,
    this.light,
    this.linkSpeed,
    this.halfDuplex = false,
    this.mainPortDown = false,
    this.subPortDown = false,
    this.portIssue,
    this.missingPort,
  });

  /// من البرج الرئيسيّ للفرعيّ (ما ينزل للفرع) ومن الفرعيّ للرئيسيّ — null لم يُقرأ.
  final int? toSubBps;
  final int? toMainBps;

  /// أضعف إشارة الطرفين (dBm) وأدنى CCQ.
  final int? signal;
  final int? ccq;
  final LinkState state;

  /// أيّ الطرفين لا يردّ ([LinkState.down]).
  final bool mainDown;
  final bool subDown;

  /// كيبلٌ ضوئيّ بين سويجين (لا لنك لاسلكيّ): أرقامه سرعة منفذه وضوء الـSFP لا الإشارة والـCCQ ([ofFiber]).
  final bool fiber;

  /// أضعف ضوء SFP مستقبَل عند الطرفين (dBm) — null: الجهاز لا يقرؤه (أو منفذٌ نحاسيّ).
  final double? light;

  /// سرعة المنفذ كما يقولها الجهاز («10Gbps» · «1000M») — الأبطأ من الطرفين.
  final String? linkSpeed;
  final bool halfDuplex;

  /// منفذ الكيبل طافٍ عند هذا الطرف — الجهاز يردّ ويقولها بنفسه ([LinkState.down]).
  final bool mainPortDown;
  final bool subPortDown;

  /// لمَ لا يُقرأ الكيبل وجهازاه يردّان ([LinkState.unknown])، واسم المنفذ الغائب.
  final FiberPortIssue? portIssue;
  final String? missingPort;

  /// حدّا ضوء الـSFP — حدّا «الفحص الشامل» لمنافذ السويجات نفسهما (devices_check): تحت ‎−25 يُنبَّه، وتحت ‎−30 سيّئ.
  static const fairLight = -25.0;
  static const weakLight = -30.0;

  /// [ra] قراءة طرف الرئيسيّ و[rb] طرف الفرعيّ (null: لم يُقرأ أو قراءته تفشل الآن)، و[aDown]/[bDown] حكم وصولٍ حديث «لا يردّ».
  static LinkFlow of({TowerReading? ra, TowerReading? rb, bool aDown = false, bool bDown = false}) {
    if (aDown || bDown) return LinkFlow(state: LinkState.down, mainDown: aDown, subDown: bDown);
    if (ra == null && rb == null) return const LinkFlow();
    // ما يرسله طرف الرئيسيّ على الهواء = ما يستقبله طرف الفرعيّ؛ الفرعيّ أوّلاً (مستقبِلٌ لوصلةٍ واحدة، وطرف الرئيسيّ قد يخدم
    // غيره). بلا واجهةٍ لاسلكيّة مقروءة (ميموزا بأسماءٍ لا تقول «لاسلكيّ»): «التنزيل» كما يحسبه البرج = الاتّجاه الأكبر.
    // (airFiber X: «راديوه» هنا هو منفذ بياناته معكوساً — [TowerReading.fromProbe].)
    final toSub = rb?.radioRxBps ?? ra?.radioTxBps ?? rb?.downBps ?? ra?.downBps;
    final toMain = rb?.radioTxBps ?? ra?.radioRxBps ?? rb?.upBps ?? ra?.upBps;
    final signal = _worst(ra?.signal, rb?.signal);
    final ccq = _worst(ra?.quality, rb?.quality);
    final tone = _worseTone(Grade.signal(signal), ccq == null ? AppTone.neutral : Grade.percentHigherBetter(ccq));
    return LinkFlow(
      toSubBps: toSub,
      toMainBps: toMain,
      signal: signal,
      ccq: ccq,
      state: switch (tone) {
        AppTone.danger => LinkState.weak,
        AppTone.warning => LinkState.fair,
        _ => LinkState.ok,
      },
    );
  }

  /// كيبلٌ ضوئيّ: ما يعبر **منفذه** عند كلّ طرف ([aPort] منفذ طرف الرئيسيّ و[bPort] منفذ الفرعيّ — كما سمّاهما الوكيل) لا
  /// «أنشط منفذ» في السويج. ما يستقبله منفذ الفرعيّ جاء من الرئيسيّ (ينزل للفرع)، وما يرسله يصعد له.
  ///
  /// «واقع»: طرفٌ لا يردّ (حكم وصولٍ حديث)، أو طرفٌ ردّ وقال إنّ المنفذ طافٍ — دليلٌ من الجهاز نفسه، لا تخمين.
  /// بلا منفذٍ محدَّد عند الطرفين لا يُعرف أيّ منفذٍ يُقرأ ⇒ «لم يُقرأ» ([FiberPortIssue.unset]) لا رقم منفذٍ آخر.
  static LinkFlow ofFiber({
    TowerReading? ra,
    TowerReading? rb,
    String? aPort,
    String? bPort,
    bool aDown = false,
    bool bDown = false,
  }) {
    if (aDown || bDown) return LinkFlow(fiber: true, state: LinkState.down, mainDown: aDown, subDown: bDown);
    final pa = ra?.port(aPort);
    final pb = rb?.port(bPort);
    final aOff = pa != null && !pa.up;
    final bOff = pb != null && !pb.up;
    if (aOff || bOff) return LinkFlow(fiber: true, state: LinkState.down, mainPortDown: aOff, subPortDown: bOff);
    if (pa == null && pb == null) {
      if (aPort == null && bPort == null) return const LinkFlow(fiber: true, portIssue: FiberPortIssue.unset);
      // منفذٌ محدَّد وجهازه قُرئ بمنافذه وليس بينها — الفرعيّ أوّلاً (منه تُقرأ السرعة)
      final miss = bPort != null && rb != null && rb.ports.isNotEmpty
          ? bPort
          : (aPort != null && ra != null && ra.ports.isNotEmpty ? aPort : null);
      return LinkFlow(fiber: true, portIssue: miss == null ? null : FiberPortIssue.missing, missingPort: miss);
    }
    final light = _weaker(pa?.sfpRx, pb?.sfpRx);
    final speed = _slower(pa?.linkSpeed, pb?.linkSpeed);
    final mb = DevicesCheck.mbpsOf(speed);
    final half = (pa?.halfDuplex ?? false) || (pb?.halfDuplex ?? false);
    final LinkState state;
    if (light != null && light < weakLight) {
      state = LinkState.weak;
    } else if ((light != null && light < fairLight) || half || (mb != null && mb <= 10)) {
      state = LinkState.fair;
    } else {
      state = LinkState.ok;
    }
    return LinkFlow(
      fiber: true,
      toSubBps: pb?.rxBps ?? pa?.txBps,
      toMainBps: pb?.txBps ?? pa?.rxBps,
      light: light,
      linkSpeed: speed,
      halfDuplex: half,
      state: state,
    );
  }

  static double? _weaker(double? x, double? y) => x == null ? y : (y == null ? x : math.min(x, y));

  /// الأبطأ من سرعتَي الطرفين (ما لا يُفهم منهما يُترك للآخر).
  static String? _slower(String? x, String? y) {
    final mx = DevicesCheck.mbpsOf(x);
    final my = DevicesCheck.mbpsOf(y);
    if (mx == null) return my == null ? (x ?? y) : y;
    if (my == null) return x;
    return mx <= my ? x : y;
  }

  static int? _worst(int? x, int? y) => x == null ? y : (y == null ? x : math.min(x, y));

  static AppTone _worseTone(AppTone x, AppTone y) {
    int rank(AppTone t) => switch (t) { AppTone.danger => 3, AppTone.warning => 2, AppTone.success => 1, _ => 0 };
    return rank(x) >= rank(y) ? x : y;
  }

  /// عدّة لنكات بين البرجين نفسيهما: مجموع ما يعبرها، وأسوأ حالها — و«واقع» للوصلة كلّها حين تقع لنكاتها كلّها وحده (لنكٌ
  /// سليم يُبقي الفرع موصولاً؛ الواقع منها يُحسب «ضعيف» للوصلة: تحتاج انتباهاً).
  static LinkFlow merge(Iterable<LinkFlow> flows) {
    final list = flows.toList();
    if (list.isEmpty) return const LinkFlow();
    if (list.length == 1) return list.single;
    int? sum(int? Function(LinkFlow f) of) {
      int? s;
      for (final f in list) {
        final v = of(f);
        if (v != null) s = (s ?? 0) + v;
      }
      return s;
    }

    final allDown = list.every((f) => f.state == LinkState.down);
    var state = allDown ? LinkState.down : LinkState.unknown;
    if (!allDown) {
      for (final f in list) {
        state = LinkState.worse(state, f.state == LinkState.down ? LinkState.weak : f.state);
      }
    }
    final allFiber = list.every((f) => f.fiber);
    return LinkFlow(
      toSubBps: sum((f) => f.toSubBps),
      toMainBps: sum((f) => f.toMainBps),
      signal: list.map((f) => f.signal).fold<int?>(null, _worst),
      ccq: list.map((f) => f.ccq).fold<int?>(null, _worst),
      state: state,
      mainDown: allDown && list.every((f) => f.mainDown),
      subDown: allDown && list.every((f) => f.subDown),
      fiber: allFiber,
      light: allFiber ? list.map((f) => f.light).fold<double?>(null, _weaker) : null,
      halfDuplex: allFiber && list.any((f) => f.halfDuplex),
      mainPortDown: allDown && list.every((f) => f.mainPortDown),
      subPortDown: allDown && list.every((f) => f.subPortDown),
    );
  }
}

/// وصلةٌ يقولها الجهازان ولم يربطها الوكيل بعد.
@immutable
class LinkSuggestion {
  const LinkSuggestion({required this.a, required this.b, required this.why});

  /// طرف الرئيسيّ (نقطة الوصول) والفرعيّ (المستقبِل) — يقلبه الوكيل إن كان العكس.
  final NetworkDevice a;
  final NetworkDevice b;

  /// «يراه بعنوانه» · «يراه باسمه» · «التردّد نفسه».
  final String why;
}

class TowerLinkSuggest {
  TowerLinkSuggest._();

  static String _mac(String? v) => (v ?? '').toLowerCase().replaceAll(RegExp('[^0-9a-f]'), '');
  static String _name(String? v) => (v ?? '').trim().toLowerCase();

  /// عنوانان للجهاز نفسه؟ المسجَّل عندنا عنوان منفذ الشبكة، وما يراه الطرف الآخر عنوان الواجهة اللاسلكيّة — وهما عند
  /// مايكروتك ويوبيكويتي متتاليان (بايتٌ واحد يختلف بقليل) أو يختلفان ببتّ «محلّيّ» في أوّل بايت.
  @visibleForTesting
  static bool macNear(String a, String b) {
    if (a.length != 12 || b.length != 12) return false;
    if (a == b) return true;
    int? at;
    for (var i = 0; i < 6; i++) {
      if (a.substring(i * 2, i * 2 + 2) == b.substring(i * 2, i * 2 + 2)) continue;
      if (at != null) return false;
      at = i;
    }
    final x = int.parse(a.substring(at! * 2, at * 2 + 2), radix: 16);
    final y = int.parse(b.substring(at * 2, at * 2 + 2), radix: 16);
    return (x - y).abs() <= 3 || (at == 0 && (x ^ y) == 0x02);
  }

  /// من قراءات الأجهزة: طرفٌ يرى الآخر بين متّصليه (بالماك ثمّ بالاسم)، أو نقطة وصولٍ بطرفٍ واحد ومستقبِلٌ على تردّدها وحدهما.
  /// لا يُقترح ما بين جهازَي البرج نفسه، ولا ما رُبط، ولا فرعيٌّ مربوط.
  static List<LinkSuggestion> find({
    required List<NetworkDevice> devices,
    required Map<int, TowerReading> readings,
    required List<TowerLink> links,
  }) {
    int tower(NetworkDevice d) => d.regionId ?? 0;
    final linkedPairs = <(int, int)>{
      for (final l in links) ...[(l.aDeviceId, l.bDeviceId), (l.bDeviceId, l.aDeviceId)],
    };
    final subs = {for (final l in links) l.bDeviceId};
    final macs = <(String, NetworkDevice)>[];
    final byName = <String, List<NetworkDevice>>{};
    for (final d in devices) {
      final m = _mac(d.mac);
      if (m.length == 12) macs.add((m, d));
      final n = _name(d.name);
      if (n.isNotEmpty) byName.putIfAbsent(n, () => []).add(d);
    }
    // صاحب العنوان (غير القارئ نفسه [self]): المطابق تماماً، وإلّا القريب منه إن كان واحداً لا غير
    NetworkDevice? ownerOf(String mac, int self) {
      NetworkDevice? near;
      var nearCount = 0;
      for (final (m, d) in macs) {
        if (d.id == self) continue;
        if (m == mac) return d;
        if (macNear(m, mac)) {
          near = d;
          nearCount++;
        }
      }
      return nearCount == 1 ? near : null;
    }
    final out = <LinkSuggestion>[];
    final seen = <(int, int)>{};
    void add(NetworkDevice x, NetworkDevice y, String why) {
      if (x.id == y.id || tower(x) == tower(y)) return;
      final rx = readings[x.id];
      final ry = readings[y.id];
      // المستقبِل فرعيّ؛ وإن لم يُعرف فصاحب قائمة المتّصلين (x) نقطة الوصول
      final xIsSub = (rx?.isStation ?? false) && !(ry?.isStation ?? false);
      final a = xIsSub ? y : x;
      final b = xIsSub ? x : y;
      if (linkedPairs.contains((a.id, b.id)) || subs.contains(b.id)) return;
      if (!seen.add((a.id, b.id)) || seen.contains((b.id, a.id))) return;
      out.add(LinkSuggestion(a: a, b: b, why: why));
    }

    for (final x in devices) {
      final r = readings[x.id];
      if (r == null) continue;
      for (final p in r.peers) {
        final m = _mac(p.mac);
        final hit = m.length == 12 ? ownerOf(m, x.id) : null;
        if (hit != null) {
          add(x, hit, tl('يراه بعنوانه'));
          continue;
        }
        final named = byName[_name(p.name)];
        if (named != null && named.length == 1) add(x, named.single, tl('يراه باسمه'));
      }
    }
    // التردّد نفسه: نقطة وصولٍ بطرفٍ واحد على الأكثر ومستقبِلٌ، وحدهما على هذا التردّد والعرض بين كلّ الأجهزة
    final byFreq = <(int, int), List<NetworkDevice>>{};
    for (final d in devices) {
      final r = readings[d.id];
      if (r == null || !r.wireless || r.frequency == null) continue;
      byFreq.putIfAbsent((r.frequency!, r.channelWidth ?? 0), () => []).add(d);
    }
    for (final pair in byFreq.values) {
      if (pair.length != 2) continue;
      final r0 = readings[pair[0].id]!;
      final r1 = readings[pair[1].id]!;
      final ap = r0.isStation ? (r1.isStation ? null : pair[1]) : (r1.isStation ? pair[0] : null);
      if (ap == null) continue;
      final sta = identical(ap, pair[0]) ? pair[1] : pair[0];
      if ((readings[ap.id]!.clients ?? 0) > 1) continue;
      add(ap, sta, tl('التردّد نفسه'));
    }
    return out;
  }
}
