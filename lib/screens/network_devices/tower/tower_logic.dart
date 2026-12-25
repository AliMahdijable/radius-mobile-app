import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';

import '../../../api/olt_profile.dart';
import '../../../core/util/format.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_band.dart';
import '../../../models/tower_layout.dart';
import '../../../services/device_read_health.dart';
import '../../../theme/colors.dart';
import '../spectrum/spectrum_logic.dart' show overlapOf;
import '../widgets/_grade.dart';
import 'tower_reading.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما يفعله الجهاز على البرج — يحدّد مستواه: اللنك في القمّة، السكتر على الحلقات، نقطة الوصول الصغيرة بالوسط،
/// والسلكيّ (راوتر/سويج/أولت) في الكابينة.
enum TowerRole { link, sector, ap, cabinet }

/// حكم وصولٍ أجراه البرج نفسه (الفحص الخفيف) ولحظته.
typedef TowerReach = ({bool reachable, DateTime at});

/// حالة الجهاز على البرج الآن — ومنها العدّ «N يردّ» ولون الجهاز ونصّ بطاقته وصفّ الكابينة.
///
/// المراجعة (١ نوفمبر): البرج لا يفحص الوصول من نفسه، ولقطة السجلّ (`lastStatus`) من لحظة فتحه — فقراءةٌ تفشل لجهازٍ لقطته
/// «متّصل» كانت تُقال «يردّ — تأكّد من الإعدادات» وتُعدّ «يردّ»، والجهاز مطفأ. الآن «يردّ» مع قراءةٍ تفشل لا يُقال إلّا بحكم
/// وصولٍ أجراه البرج **بعد** بدء الفشل ([ReachVerdict.covers]).
enum TowerLive {
  /// قراءته لم تفشل (تُقرأ، أو لم تُقرأ بعد، أو لا تُقرأ أصلاً) ولقطته ليست «لا يردّ».
  ok,

  /// قراءته تفشل وفحص الوصول بعد الفشل يقول «يردّ»: إعداداته لا الجهاز — كهرمانيّ «تحقّق من الإعدادات»، ويُعدّ «يردّ».
  settings,

  /// قراءته تفشل ولا حكم وصولٍ بعد الفشل بعد (يُفحص الآن) — أحمر «تعذّر الاتّصال» وخارج «يردّ»، كما قبل ١ نوفمبر.
  failing,

  /// لا يردّ — لقطة السجلّ، أو فحص البرج بعد الفشل.
  down;

  /// يُعدّ في «N يردّ».
  bool get answers => this == ok || this == settings;

  /// [failedSince] بدء فشل قراءة البرج الجاري (null = لا فشل)؛ [reach] آخر فحص وصولٍ أجراه البرج.
  static TowerLive of({
    required String lastStatus,
    DateTime? failedSince,
    TowerReach? reach,
    required DateTime now,
  }) {
    if (failedSince == null) return lastStatus == 'offline' ? down : ok;
    if (reach != null && ReachVerdict.covers(checkedAt: reach.at, since: failedSince, now: now)) {
      return reach.reachable ? settings : down;
    }
    return lastStatus == 'offline' ? down : failing;
  }
}

/// من أين جاء الشكل: حفظه الوكيل، أو الموديل، أو العلامة، أو النوع المكتوب، أو ما قرأناه من الجهاز.
enum ShapeSource { saved, model, brand, type, reading }

/// من أين جاء الاتّجاه: ثبّته الوكيل، أو محفوظٌ تقريبيّ، أو من اسم الجهاز، أو توزيعٌ تلقائيّ.
enum AzimuthSource { fixed, saved, name, auto }

/// شكل الجهاز من موديله — نفس الموديل يُرسم بنفس الشكل عند كلّ وكيل.
///
/// النوع الذي يكتبه الوكيل لا يُعتمد أوّلاً: عند popq سُجّلت الـBaseBox «راوتر» وهي سكاتر. الموديل أوّلاً،
/// ثمّ العلامة، ثمّ النوع المكتوب — وما قرأناه من الجهاز يصحّح الأضعف ([refine]).
class TowerShapes {
  TowerShapes._();

  static List<String> tokens(String s) =>
      RegExp(r'[a-z0-9]+').allMatches(s.toLowerCase()).map((m) => m.group(0)!).toList();

  /// القواعد بالترتيب (الأوّل يفوز). الكلمة من 3 أحرف فأكثر تطابق **بداية** كلمةٍ من الموديل، والأقصر تطابقها كلّها.
  /// الصحن قبل السكتر (RocketDish ليس Rocket)، واللوحة قبل السكتر (SXT SA5 لوحة، لا Mimosa A5).
  static const rules = <(TowerShape, List<String>)>[
    (TowerShape.olt, ['olt', 'v1600', 'v1601', 'v2802', 'v2808', 'p3600', 'p3608', 'p3616', 'gp3600', 'p3310', 'epon', 'gpon']),
    (TowerShape.omni, ['omnitik', 'rbomnitik', 'groove', 'rbgroove', 'omni']),
    (TowerShape.panel, ['sxt', 'rbsxt', 'nanostation', 'nsm', 'loco', 'liteap', 'qrt', 'rbqrt', 'est']),
    (TowerShape.dish, [
      'powerbeam', 'pbe', 'nanobeam', 'nbe', 'litebeam', 'lbe', 'airfiber', 'af', 'af5', 'af24', 'af60', 'af11', 'gbe',
      'lhg', 'rblhg', 'ldf', 'rbldf', 'dynadish', 'disc', 'rbdisc', 'rocketdish', 'cube', 'b5', 'b5c', 'b5x', 'b11', 'b24',
      'c5', 'c5c', 'c5x',
    ]),
    (TowerShape.sector, ['basebox', 'rb912uag', 'mantbox', 'rb921gs', 'netbox', 'netmetal', 'rocket', 'prism', 'a5', 'a5c', 'a5x', 'sector']),
    (TowerShape.router, [
      'ccr', 'rb4011', 'rb5009', 'rb3011', 'rb2011', 'rb1100', 'rb750', 'rb760', 'rb951', 'rbd52g', 'rbd53', 'hex', 'hap',
      'l009', 'edgerouter', 'er', 'chr', 'x86', 'router',
    ]),
    (TowerShape.sw, ['crs', 'css', 'edgeswitch', 'usw', 'switch', 'catalyst', 'ws', 'sg', 'cbs', 's2528', 's5750', 's2910', 'rg']),
  ];

  static bool _hit(List<String> tokens, String key) =>
      key.length >= 3 ? tokens.any((t) => t.startsWith(key)) : tokens.contains(key);

  static ({TowerShape shape, ShapeSource source}) detect(NetworkDevice d) {
    final t = tokens(d.model ?? '');
    if (t.isNotEmpty) {
      for (final (shape, keys) in rules) {
        if (keys.any((k) => _hit(t, k))) return (shape: shape, source: ShapeSource.model);
      }
    }
    final brand = d.brand.toLowerCase();
    if (brand == 'vsol' || brand == 'bdcom' || OltProfile.fromDevice(d).opensOltPanel) {
      return (shape: TowerShape.olt, source: ShapeSource.brand);
    }
    if (brand == 'cisco' || brand == 'ruijie') return (shape: TowerShape.sw, source: ShapeSource.brand);
    final byType = switch (d.type) {
      'sector' => TowerShape.sector,
      'link' => TowerShape.dish,
      'ap' => TowerShape.panel,
      'router' => TowerShape.router,
      'switch' => TowerShape.sw,
      _ => TowerShape.other,
    };
    return (shape: byType, source: ShapeSource.type);
  }

  /// ما قرأناه يصحّح الشكل حين جاء من العلامة أو النوع المكتوب وحدهما (الموديل والمحفوظ لا يُمسّان).
  static ({TowerShape shape, ShapeSource source}) refine(
    ({TowerShape shape, ShapeSource source}) base,
    TowerReading? r,
  ) {
    if (r == null || base.source == ShapeSource.model || base.source == ShapeSource.saved) return base;
    if (base.shape == TowerShape.olt) return base;
    const radios = {TowerShape.sector, TowerShape.dish, TowerShape.panel, TowerShape.omni};
    if (!r.wireless) {
      return radios.contains(base.shape) ? (shape: TowerShape.router, source: ShapeSource.reading) : base;
    }
    final c = r.clients ?? 0;
    if (r.isAccessPoint && c >= 3) return (shape: TowerShape.sector, source: ShapeSource.reading);
    if (c <= 1) return (shape: TowerShape.dish, source: ShapeSource.reading);
    return (shape: TowerShape.panel, source: ShapeSource.reading);
  }

  static TowerRole roleOf(TowerShape shape, TowerReading? r) {
    if (r != null && r.wireless) {
      final c = r.clients ?? 0;
      if (r.isStation) return TowerRole.link;
      if (c == 1 && shape == TowerShape.dish) return TowerRole.link;
      if (c >= 3 && r.isAccessPoint) {
        return shape == TowerShape.panel || shape == TowerShape.omni ? TowerRole.ap : TowerRole.sector;
      }
    }
    return switch (shape) {
      TowerShape.dish => TowerRole.link,
      TowerShape.sector => TowerRole.sector,
      TowerShape.panel || TowerShape.omni => TowerRole.ap,
      _ => TowerRole.cabinet,
    };
  }

  /// عرض الحزمة الافتراضيّ بالرسم.
  static int defaultBeam(TowerShape s) => switch (s) {
        TowerShape.sector => 90,
        TowerShape.panel => 60,
        TowerShape.omni => 360,
        TowerShape.dish => 8,
        _ => 0,
      };
}

/// اتّجاهٌ مكتوب في اسم الجهاز أو موقعه أو ملاحظته: «45°» · «شمال شرق» · «north». تلميحٌ تقريبيّ لا تثبيت.
int? hintAzimuthFromText(String text) {
  var t = text.toLowerCase();
  t = t.replaceAll(RegExp('[ً-ْـ]'), '');
  t = t.replaceAll(RegExp('[أإآ]'), 'ا');
  t = t.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m.group(0)!.codeUnitAt(0) - 0x0660}');
  final deg = RegExp(r'(\d{1,3})\s*(?:°|درجه|درجة|deg)').firstMatch(t);
  if (deg != null) {
    final v = int.parse(deg.group(1)!);
    if (v <= 360) return v % 360;
  }
  final n = t.contains('شمال') || RegExp(r'\bnorth').hasMatch(t);
  final s = t.contains('جنوب') || RegExp(r'\bsouth').hasMatch(t);
  final e = t.contains('شرق') || RegExp(r'\beast').hasMatch(t);
  final w = t.contains('غرب') || RegExp(r'\bwest').hasMatch(t);
  if ((n && s) || (e && w)) return null;
  if (n && e) return 45;
  if (s && e) return 135;
  if (s && w) return 225;
  if (n && w) return 315;
  if (n) return 0;
  if (e) return 90;
  if (s) return 180;
  if (w) return 270;
  final pair = RegExp(r'\b(ne|nw|se|sw)\b').firstMatch(t)?.group(1);
  return switch (pair) { 'ne' => 45, 'se' => 135, 'sw' => 225, 'nw' => 315, _ => null };
}

/// ترتيبٌ طبيعيّ للأسماء: «جهاز 3» قبل «جهاز 10».
int naturalCompare(String a, String b) {
  final re = RegExp(r'\d+|\D+');
  final pa = re.allMatches(a).map((m) => m.group(0)!).toList();
  final pb = re.allMatches(b).map((m) => m.group(0)!).toList();
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final x = pa[i];
    final y = pb[i];
    final nx = int.tryParse(x);
    final ny = int.tryParse(y);
    final c = (nx != null && ny != null) ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return pa.length.compareTo(pb.length);
}

int normDeg(num a) => ((a.round() % 360) + 360) % 360;

int angleGap(int a, int b) {
  final d = (normDeg(a) - normDeg(b)).abs();
  return d > 180 ? 360 - d : d;
}

/// يباعد بين أجهزةٍ متداخلة على المنظر — المالك ٢٩ أكتوبر: «حل مشكلة تزاحم الأجهزة».
///
/// [centers] مراكز صناديقها (الرمز وشارته تحته) بحجم [box] لكلٍّ. الدفع أفقيٌّ ما أمكن (يبقى الجهاز على ارتفاع حلقته)،
/// وعموديٌّ حين يكون التداخل العموديّ أصغر بكثير، والكلّ داخل [bounds] وخارج [obstacles] (الكابينة وأزرار المنظر).
/// نقيّة بلا رسم — تُختبر وحدها. الترتيب محفوظ.
List<Offset> spreadApart(
  List<Offset> centers,
  Size box,
  Rect bounds, {
  List<Rect> obstacles = const [],
  double gap = 6,
  int rounds = 40,
}) {
  final pts = [...centers];
  if (pts.isEmpty || (pts.length < 2 && obstacles.isEmpty)) return pts;
  final w = box.width + gap;
  final h = box.height + gap;
  final minX = bounds.left + box.width / 2;
  final maxX = math.max(minX, bounds.right - box.width / 2);
  final minY = bounds.top + box.height / 2;
  final maxY = math.max(minY, bounds.bottom - box.height / 2);
  for (var round = 0; round < rounds; round++) {
    var moved = false;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final dx = pts[j].dx - pts[i].dx;
        final dy = pts[j].dy - pts[i].dy;
        final ox = w - dx.abs();
        final oy = h - dy.abs();
        if (ox <= 0.5 || oy <= 0.5) continue;
        moved = true;
        if (ox <= oy * 1.6) {
          // متطابقان أفقيّاً ⇒ الأوّل يميناً والثاني يساراً (حتميّ لا عشوائيّ).
          final dir = dx == 0 ? -1.0 : dx.sign;
          final step = dir * ox / 2;
          pts[i] = Offset(pts[i].dx - step, pts[i].dy);
          pts[j] = Offset(pts[j].dx + step, pts[j].dy);
        } else {
          final dir = dy == 0 ? 1.0 : dy.sign;
          final step = dir * oy / 2;
          pts[i] = Offset(pts[i].dx, pts[i].dy - step);
          pts[j] = Offset(pts[j].dx, pts[j].dy + step);
        }
      }
    }
    // العوائق: يخرج الصندوق من أقرب جهة (أقلّ إزاحة).
    for (var i = 0; i < pts.length; i++) {
      final b = Rect.fromCenter(center: pts[i], width: box.width, height: box.height);
      for (final o in obstacles) {
        if (!b.overlaps(o)) continue;
        final left = b.right - o.left;
        final right = o.right - b.left;
        final up = b.bottom - o.top;
        final down = o.bottom - b.top;
        final m = [left, right, up, down].reduce(math.min);
        pts[i] = m == left
            ? pts[i].translate(-left - 1, 0)
            : m == right
                ? pts[i].translate(right + 1, 0)
                : m == up
                    ? pts[i].translate(0, -up - 1)
                    : pts[i].translate(0, down + 1);
        moved = true;
        break;
      }
    }
    for (var i = 0; i < pts.length; i++) {
      pts[i] = Offset(pts[i].dx.clamp(minX, maxX), pts[i].dy.clamp(minY, maxY));
    }
    if (!moved) break;
  }
  return pts;
}

/// جهازٌ بمكانه النهائيّ على البرج — من المحفوظ، وإلّا من الترتيب التلقائيّ.
@immutable
class ArrangedDevice {
  const ArrangedDevice({
    required this.device,
    required this.shape,
    required this.shapeSource,
    required this.role,
    required this.level,
    required this.azimuth,
    required this.beamwidth,
    required this.azimuthSource,
    required this.placement,
  });

  final NetworkDevice device;
  final TowerShape shape;
  final ShapeSource shapeSource;
  final TowerRole role;
  final TowerLevel level;

  /// `null` للكابينة — لا اتّجاه لها.
  final int? azimuth;
  final int beamwidth;
  final AzimuthSource azimuthSource;

  /// ما يُحفظ لو ضغط «رتّبها لي» أو عدّل.
  final TowerPlacement placement;

  bool get fixed => placement.fixed;
  bool get onTower => level != TowerLevel.base;

  /// الاسم يقول «سكتر» والجهاز لنك — يُذكر للوكيل في «رتّبها لي».
  bool get nameSaysSectorButLink {
    final n = device.name.toLowerCase();
    return role == TowerRole.link && (n.contains('سكتر') || n.contains('sector'));
  }
}

class TowerArrange {
  TowerArrange._();

  /// يرتّب أجهزة برجٍ واحد. حتميّ: نفس الأجهزة والقراءات ⇒ نفس الرسم على كلّ هاتف (فلا يُحفظ شيءٌ دون طلب).
  ///
  /// [rearrange] = «رتّبها من جديد»: يتجاهل المحفوظ التقريبيّ، ويُبقي ما ثبّته الوكيل وما اختاره من شكل.
  static Map<int, ArrangedDevice> arrange(
    List<NetworkDevice> devices, {
    Map<int, TowerReading> readings = const {},
    Map<int, TowerPlacement> saved = const {},
    bool rearrange = false,
  }) {
    final ordered = [...devices]..sort((a, b) => naturalCompare(a.name, b.name));
    final shapes = <int, ({TowerShape shape, ShapeSource source})>{};
    final roles = <int, TowerRole>{};
    final keepSaved = <int, bool>{};
    for (final d in ordered) {
      final sp = saved[d.id];
      final reading = readings[d.id];
      final s = sp?.shape != null
          ? (shape: sp!.shape!, source: ShapeSource.saved)
          : TowerShapes.refine(TowerShapes.detect(d), reading);
      shapes[d.id] = s;
      roles[d.id] = TowerShapes.roleOf(s.shape, reading);
      keepSaved[d.id] = sp != null && (sp.fixed || !rearrange);
    }

    // ── الاتّجاه: المحفوظ ⇒ المكتوب في الاسم ⇒ توزيعٌ متساوٍ لكلّ مجموعة ──────────────────────
    final azimuth = <int, int?>{};
    final azSource = <int, AzimuthSource>{};
    for (final role in [TowerRole.link, TowerRole.sector, TowerRole.ap]) {
      final group = ordered.where((d) => roles[d.id] == role).toList();
      final known = <int>[];
      final unknown = <NetworkDevice>[];
      for (final d in group) {
        final sp = saved[d.id];
        if (keepSaved[d.id]! && sp?.azimuth != null) {
          azimuth[d.id] = sp!.azimuth;
          azSource[d.id] = sp.fixed ? AzimuthSource.fixed : AzimuthSource.saved;
          known.add(sp.azimuth!);
          continue;
        }
        final hint = hintAzimuthFromText('${d.name} ${d.location ?? ''} ${d.notes ?? ''}');
        if (hint != null) {
          azimuth[d.id] = hint;
          azSource[d.id] = AzimuthSource.name;
          known.add(hint);
        } else {
          unknown.add(d);
        }
      }
      if (unknown.isEmpty) continue;
      final total = unknown.length + known.length;
      final offset = switch (role) { TowerRole.link => 135, TowerRole.ap => 20, _ => 0 };
      final slots = [for (var i = 0; i < total; i++) normDeg(offset + i * 360 / total)];
      for (final k in known) {
        if (slots.length <= unknown.length) break;
        var best = 0;
        for (var i = 1; i < slots.length; i++) {
          if (angleGap(slots[i], k) < angleGap(slots[best], k)) best = i;
        }
        slots.removeAt(best);
      }
      for (var i = 0; i < unknown.length; i++) {
        azimuth[unknown[i].id] = slots[i];
        azSource[unknown[i].id] = AzimuthSource.auto;
      }
    }

    // ── المستوى: المحفوظ، وإلّا من الدور؛ والسكاتر حلقتان متناوبتان بترتيب الاتّجاه ──────────────
    final level = <int, TowerLevel>{};
    for (final d in ordered) {
      final sp = saved[d.id];
      if (keepSaved[d.id]! && sp?.level != null) {
        level[d.id] = sp!.level!;
        continue;
      }
      switch (roles[d.id]!) {
        case TowerRole.link:
          level[d.id] = TowerLevel.top;
        case TowerRole.ap:
          level[d.id] = TowerLevel.mid;
        case TowerRole.cabinet:
          level[d.id] = TowerLevel.base;
        case TowerRole.sector:
          break;
      }
    }
    final ring = ordered.where((d) => roles[d.id] == TowerRole.sector && !level.containsKey(d.id)).toList()
      ..sort((a, b) {
        final c = (azimuth[a.id] ?? 0).compareTo(azimuth[b.id] ?? 0);
        return c != 0 ? c : naturalCompare(a.name, b.name);
      });
    for (var i = 0; i < ring.length; i++) {
      level[ring[i].id] = i.isEven ? TowerLevel.upper : TowerLevel.lower;
    }

    final out = <int, ArrangedDevice>{};
    for (final d in ordered) {
      final sp = saved[d.id];
      final s = shapes[d.id]!;
      final role = roles[d.id]!;
      final lv = level[d.id]!;
      final az = role == TowerRole.cabinet && lv == TowerLevel.base ? null : (azimuth[d.id] ?? 0);
      final beam = (keepSaved[d.id]! ? sp?.beamwidth : null) ?? TowerShapes.defaultBeam(s.shape);
      final fixed = sp?.fixed ?? false;
      out[d.id] = ArrangedDevice(
        device: d,
        shape: s.shape,
        shapeSource: s.source,
        role: role,
        level: lv,
        azimuth: az,
        beamwidth: beam,
        azimuthSource: az == null ? (fixed ? AzimuthSource.fixed : AzimuthSource.auto) : (azSource[d.id] ?? AzimuthSource.auto),
        placement: TowerPlacement(
          deviceId: d.id,
          level: lv,
          azimuth: az,
          beamwidth: beam == 0 ? null : beam,
          fixed: fixed,
          shape: sp?.shape,
        ),
      );
    }
    return out;
  }
}

/// ما يحتاج انتباه الوكيل على البرج — من قراءاتٍ حقيقيّة فقط، وبسلّم القسم الموحّد ([Grade]).
@immutable
class TowerAlert {
  const TowerAlert({
    required this.deviceId,
    required this.tone,
    required this.chip,
    required this.detail,
    this.otherId,
  });

  final int deviceId;
  final AppTone tone;

  /// نصٌّ قصير لشريط «يحتاج انتباهاً».
  final String chip;

  /// السطر الكامل في بطاقة الجهاز.
  final String detail;

  /// الجهاز الثاني في تداخل التردّد.
  final int? otherId;
}

class TowerAttention {
  TowerAttention._();

  /// مشتركون على سكترٍ واحد يُعدّ عندها مزدحماً.
  static const crowdedClients = 40;

  static List<TowerAlert> compute(
    Map<int, ArrangedDevice> arranged,
    Map<int, TowerReading> readings,
  ) {
    // المطفأ أوّلاً دائماً — جهازٌ لا يردّ أخطر من أيّ رقمٍ ضعيف.
    final down = <TowerAlert>[];
    final out = <TowerAlert>[];
    final list = arranged.values.toList();
    for (final a in list) {
      final d = a.device;
      final r = readings[d.id];
      if (d.lastStatus == 'offline') {
        down.add(TowerAlert(
          deviceId: d.id,
          tone: AppTone.danger,
          chip: tl('{0} · لا يردّ', [d.name]),
          detail: tl('الجهاز لا يردّ{0}', [_since(d.statusSince)]),
        ));
        continue;
      }
      if (r == null) continue;
      final radio = a.role != TowerRole.cabinet && r.wireless;
      if (radio && (r.clients ?? 0) > 0 && r.quality != null) {
        final tone = Grade.percentHigherBetter(r.quality);
        if (tone == AppTone.danger || tone == AppTone.warning) {
          out.add(TowerAlert(
            deviceId: d.id,
            tone: tone,
            chip: tl('{0} · CCQ {1}٪', [d.name, r.quality]),
            detail: tone == AppTone.danger
                ? tl('جودة الاتّصال CCQ ضعيفة ({0}٪) — تداخلٌ أو مشتركون بإشارةٍ ضعيفة', [r.quality])
                : tl('جودة الاتّصال CCQ متوسّطة ({0}٪)', [r.quality]),
          ));
        }
      }
      if (a.role == TowerRole.link && r.signal != null) {
        final tone = Grade.signal(r.signal);
        if (tone == AppTone.danger || tone == AppTone.warning) {
          out.add(TowerAlert(
            deviceId: d.id,
            tone: tone,
            chip: tl('{0} · إشارة {1}', [d.name, r.signal]),
            detail: tl('إشارة اللنك {0} dBm', [r.signal]),
          ));
        }
      }
      if ((a.role == TowerRole.sector || a.role == TowerRole.ap) && (r.clients ?? 0) >= crowdedClients) {
        out.add(TowerAlert(
          deviceId: d.id,
          tone: AppTone.warning,
          chip: tl('{0} · مزدحم {1}', [d.name, r.clients]),
          detail: tl('مزدحم: {0} مشتركاً على جهازٍ واحد', [r.clients]),
        ));
      }
    }

    // تردّدٌ متداخل على البرج نفسه — يُستثنى زوجٌ ثبّت الوكيل أنّه متعاكس (إعادة استعمال القناة ظهراً لظهر).
    // تنبيهٌ واحد لكلّ مجموعةٍ متشابكة لا لكلّ زوج: سبعة سكاتر على قناةٍ واحدة كانت ٢١ شريحة تدفن ما سواها.
    final radios = list
        .where((a) => (a.role == TowerRole.sector || a.role == TowerRole.ap) && readings[a.device.id]?.shownFrequency != null)
        .toList();
    final links = <int, Set<int>>{};
    for (var i = 0; i < radios.length; i++) {
      for (var j = i + 1; j < radios.length; j++) {
        final a = radios[i];
        final b = radios[j];
        final ra = readings[a.device.id]!;
        final rb = readings[b.device.id]!;
        if (!channelsOverlap(ra, rb)) continue;
        if (a.fixed && b.fixed && a.azimuth != null && b.azimuth != null && angleGap(a.azimuth!, b.azimuth!) > 120) {
          continue;
        }
        (links[i] ??= {}).add(j);
        (links[j] ??= {}).add(i);
      }
    }
    final seen = <int>{};
    for (var i = 0; i < radios.length; i++) {
      if (seen.contains(i) || !links.containsKey(i)) continue;
      final group = <int>[];
      final stack = [i];
      while (stack.isNotEmpty) {
        final k = stack.removeLast();
        if (!seen.add(k)) continue;
        group.add(k);
        stack.addAll(links[k] ?? const <int>{});
      }
      group.sort();
      final members = [for (final k in group) radios[k]];
      final a = members[0];
      final b = members[1];
      final ra = readings[a.device.id]!;
      final rb = readings[b.device.id]!;
      out.add(TowerAlert(
        deviceId: b.device.id,
        otherId: a.device.id,
        tone: AppTone.warning,
        chip: members.length == 2
            ? tl('{0} و{1} · تردّد متداخل', [a.device.name, b.device.name])
            : tl('{0} على {1} · تردّد متداخل', [arCount(members.length, one: tl('جهاز'), two: tl('جهازان'), few: tl('أجهزة'), many: tl('جهازاً')), ra.shownFrequency]),
        detail: members.length == 2
            ? tl('تردّده {0} قريبٌ من {1} ({2}) — غيّر تردّد أحدهما', [rb.shownFrequency, a.device.name, ra.shownFrequency])
            : tl('على قناةٍ واحدة تقريباً: {0} — وزّع تردّداتها، أو ثبّت '
                'اتّجاهاتها بالبوصلة إن كانت متعاكسة', [members.map((m) => m.device.name).join(tl('، '))]),
      ));
    }

    int rank(AppTone t) => t == AppTone.danger ? 0 : (t == AppTone.warning ? 1 : 2);
    final indexed = [for (var i = 0; i < out.length; i++) (i, out[i])];
    indexed.sort((x, y) {
      final c = rank(x.$2.tone).compareTo(rank(y.$2.tone));
      return c != 0 ? c : x.$1.compareTo(y.$1);
    });
    return [...down, for (final e in indexed) e.$2];
  }

  /// هل تتراكب قناتا جهازين على البرج؟ (٢٠ ديسمبر — حسابٌ واحد مع «تشابك التردّدات»: [overlapOf].)
  ///
  /// حين قُرئ نطاق أحدهما ([TowerReading.bands]): بحافّتَي كلّ قناة — «التردّد» قناة تحكّم يمتدّ العرض منها لأعلى أو لأسفل،
  /// ومن عامله مركزاً حكم على 5180 الممتدّة لأسفل و5200 بالتداخل وهما متجاورتان نظيفتان، وفاتته 5180 الممتدّة لأعلى مع 5210.
  /// والتراكب «المحتمل» (عرضٌ ٤٠ فأكثر لم يُقرأ اتّجاهه) تنبيهٌ أيضاً. ولمّا لا نطاق للاثنين: بالتردّد والعرض كما كان
  /// (العرض المجهول ٢٠).
  static bool channelsOverlap(TowerReading a, TowerReading b) {
    if (a.bands.isEmpty && b.bands.isEmpty) {
      if (a.frequency == null || b.frequency == null) return false;
      return (a.frequency! - b.frequency!).abs() < ((a.channelWidth ?? 20) + (b.channelWidth ?? 20)) / 2;
    }
    List<RadioBand> of(TowerReading r) =>
        r.bands.isNotEmpty ? r.bands : [if (r.frequency != null) RadioBand.control(r.frequency!, r.channelWidth ?? 20)];
    final xs = of(a);
    final ys = of(b);
    return xs.any((x) => ys.any((y) => x.family == y.family && overlapOf(x, y, adjacent: false) != null));
  }

  static String _since(DateTime? at) {
    final s = NetworkDeviceLabels.since(at);
    return s == null ? '' : ' $s';
  }
}

/// نصوص البرج الثابتة.
class TowerText {
  TowerText._();

  static List<String> get _dirs => _dirsTl.value;
  static final _dirsTl = TlMemo(() => [tl('شمال'), tl('شمال شرق'), tl('شرق'), tl('جنوب شرق'), tl('جنوب'), tl('جنوب غرب'), tl('غرب'), tl('شمال غرب')]);

  static String dir(int az) => _dirs[(normDeg(az) / 45).round() % 8];

  static String level(TowerLevel l) => switch (l) {
        TowerLevel.top => tl('القمّة'),
        TowerLevel.upper => tl('المستوى العلوي'),
        TowerLevel.mid => tl('المستوى الأوسط'),
        TowerLevel.lower => tl('المستوى السفلي'),
        TowerLevel.base => tl('كابينة الأرض'),
      };

  static String levelShort(TowerLevel l) => switch (l) {
        TowerLevel.top => tl('القمّة'),
        TowerLevel.upper => tl('العلوي'),
        TowerLevel.mid => tl('الأوسط'),
        TowerLevel.lower => tl('السفلي'),
        TowerLevel.base => tl('الكابينة'),
      };

  static String shape(TowerShape s) => switch (s) {
        TowerShape.sector => tl('سكتر'),
        TowerShape.dish => tl('صحن لنك'),
        TowerShape.panel => tl('لوحة مسطّحة'),
        TowerShape.omni => tl('أومني'),
        TowerShape.router => tl('راوتر'),
        TowerShape.sw => tl('سويتش'),
        TowerShape.olt => tl('أولت'),
        TowerShape.other => tl('جهاز آخر'),
      };

  static String role(TowerRole r) => switch (r) {
        TowerRole.link => tl('لنك'),
        TowerRole.sector => tl('سكتر'),
        TowerRole.ap => tl('نقطة وصول'),
        TowerRole.cabinet => tl('في الكابينة'),
      };

  static String type(TowerType t) => switch (t) {
        TowerType.lattice => tl('برج شبكي'),
        TowerType.pole => tl('عمود'),
        TowerType.roof => tl('سطح بناية'),
        TowerType.guyed => tl('صاري بحبال'),
        TowerType.minaret => tl('منارة'),
        TowerType.utility => tl('عمود كهرباء'),
      };

  /// مدّة التشغيل بالعربيّ: صيغة RouterOS («3w3d12h34m6s») تُترجَم، وما كُتب بالعربيّ (يوبيكويتي) يبقى.
  static String uptime(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '—';
    final t = raw.trim();
    if (!RegExp(r'^(\d+[wdhms])+$').hasMatch(t)) return t;
    int g(String u) => int.tryParse(RegExp('(\\d+)$u').firstMatch(t)?.group(1) ?? '') ?? 0;
    final w = g('w'), d = g('d'), h = g('h'), m = g('m(?!s)');
    String and(String a, int n, String Function(int) f) => n > 0 ? tl('{0} و{1}', [a, f(n)]) : a;
    if (w > 0) return and(arWeeks(w), d, arDays);
    if (d > 0) return and(arDays(d), h, arHours);
    if (h > 0) return and(arHours(h), m, arMinutes);
    if (m > 0) return arMinutes(m);
    return tl('أقلّ من دقيقة');
  }

  /// «14 Mbps» · «820 Kbps» · «—».
  static String bps(int? bps) {
    if (bps == null) return '—';
    if (bps >= 1000000000) return '${(bps / 1e9).toStringAsFixed(bps >= 10e9 ? 0 : 1)} Gbps';
    if (bps >= 1000000) return '${(bps / 1e6).toStringAsFixed(bps >= 10e6 ? 0 : 1)} Mbps';
    if (bps >= 1000) return '${(bps / 1e3).round()} Kbps';
    return '$bps bps';
  }

  static String source(AzimuthSource s) => switch (s) {
        AzimuthSource.fixed => tl('مثبّت'),
        AzimuthSource.saved => tl('تقريبيّ'),
        AzimuthSource.name => tl('من الاسم'),
        AzimuthSource.auto => tl('تقريبيّ'),
      };
}
