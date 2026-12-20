import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'spectrum_logic.dart';

/// رسم «تشابك التردّدات»: شريطٌ عامّ للطيف كلّه ([SpectrumOverview])، وتكبيرٌ لكلّ مجموعةٍ متشابكة ([SpectrumCloseUp]).
///
/// على شاشة هاتف لا يتّسع الطيف كلّه لأسماء الأجهزة (٦٤٠ MHz على ٣٤٠ بكسل = نصف بكسل للميغا): فالشريط العامّ يقول «أين»
/// بمربّعاتٍ ملوّنة بلا نصّ، والتكبير يقول «من يغطّي من» — صفٌّ لكلّ راديو باسمه كاملاً ونطاقه مستطيلاً على محورٍ واحد.
/// المحور دائماً من اليسار (الأدنى تردّداً) لليمين، لا يقلبه اتّجاه الواجهة.

enum SpectrumBarState { clear, adjacent, conflict }

SpectrumBarState barStateOf(SpectrumRadio r, SpectrumReport report) {
  if (report.isConflicted(r)) return SpectrumBarState.conflict;
  final touch = report.conflicts.any((c) => c.kind == OverlapKind.adjacent && c.involves(r));
  return touch ? SpectrumBarState.adjacent : SpectrumBarState.clear;
}

/// ألوان المستطيل من لوحة التطبيق: (الباهت، الأغمق للحتميّ، الحدّ، النصّ فوقه).
(Color soft, Color strong, Color edge, Color ink) barColors(SpectrumBarState st) => switch (st) {
      SpectrumBarState.conflict => (AppTone.danger.softBg, AppTone.danger.softBorder, AppTone.danger.fill, AppTone.danger.onSoft),
      SpectrumBarState.adjacent => (AppTone.warning.softBg, AppTone.warning.softBorder, AppTone.warning.fill, AppTone.warning.onSoft),
      SpectrumBarState.clear => (AppColors.surfaceSunken, AppColors.border, AppColors.borderStrong, AppColors.textMid),
    };

@immutable
class SpectrumBar {
  const SpectrumBar(this.radio, this.lane, this.x0, this.x1, this.coreX0, this.coreX1);
  final SpectrumRadio radio;
  final int lane;

  /// أوسع ما يحتمله النطاق، وداخله الحتميّ (يتطابقان حين الحافّتان مؤكَّدتان).
  final double x0, x1, coreX0, coreX1;
}

/// توزيعٌ خطّيّ: [lowMhz]–[highMhz] على [width] بكسلاً.
@immutable
class SpectrumChartLayout {
  const SpectrumChartLayout(this.lowMhz, this.highMhz, this.width, this.bars, this.lanes);
  final double lowMhz, highMhz, width;
  final List<SpectrumBar> bars;
  final int lanes;

  static const empty = SpectrumChartLayout(0, 1, 0, [], 0);

  /// بكسل لكلّ MHz.
  double get scale => width / (highMhz - lowMhz);
  double xOf(double mhz) => ((mhz - lowMhz) * scale).clamp(0, width).toDouble();
}

/// يوزّع [radios] (عائلةٌ واحدة) خطّيّاً على [width]، بهامش [padMhz] من الجهتين (مقرَّباً لعشرات الميغا). المتراكبة في مساراتٍ
/// متتالية فلا يحجب مستطيلٌ جاره.
SpectrumChartLayout layoutSpectrum(List<SpectrumRadio> radios, {required double width, double padMhz = 10, double laneGapPx = 1}) {
  if (radios.isEmpty || width <= 0) return SpectrumChartLayout.empty;
  final sorted = [...radios]..sort((a, b) => a.band.lowMhz.compareTo(b.band.lowMhz));
  final lo = ((sorted.map((r) => r.band.lowMhz).reduce(math.min) - padMhz) / 10).floor() * 10.0;
  final hi = ((sorted.map((r) => r.band.highMhz).reduce(math.max) + padMhz) / 10).ceil() * 10.0;
  final base = SpectrumChartLayout(lo, hi, width, const [], 0);
  final lanesEnd = <double>[];
  final bars = <SpectrumBar>[];
  for (final r in sorted) {
    final x0 = base.xOf(r.band.lowMhz);
    final x1 = base.xOf(r.band.highMhz);
    var lane = lanesEnd.indexWhere((end) => end + laneGapPx <= x0);
    if (lane < 0) {
      lane = lanesEnd.length;
      lanesEnd.add(x1);
    } else {
      lanesEnd[lane] = x1;
    }
    bars.add(SpectrumBar(r, lane, x0, x1, base.xOf(r.band.coreLow), base.xOf(r.band.coreHigh)));
  }
  return SpectrumChartLayout(lo, hi, width, bars, lanesEnd.length);
}

/// خطوة علامات المحور: أصغر خطوةٍ «مستديرة» تترك بين العلامتين متّسعاً لرقمها.
double tickStep(double scale, {double minPx = 44}) {
  for (final s in const [5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0]) {
    if (s * scale >= minPx) return s;
  }
  return 10000;
}

const _tabular = [FontFeature.tabularFigures()];

TextPainter _measure(String s, TextStyle style, TextScaler scaler) =>
    TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();

// ═══════════════════════════════ الشريط العامّ ═══════════════════════════════

/// الطيف كلّه في شريطٍ واحد: مربّعٌ لكلّ راديو بلون حاله (متشابك · متلاصق · سليم)، والفراغ فراغ.
class SpectrumOverview extends StatelessWidget {
  const SpectrumOverview({super.key, required this.radios, required this.report});

  /// راديوات عائلةٍ واحدة (بنطاقها).
  final List<SpectrumRadio> radios;
  final SpectrumReport report;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, c) {
      final layout = layoutSpectrum(radios, width: c.maxWidth);
      const laneH = 12.0;
      final axisH = scaler.scale(14) + 6;
      return Semantics(
        label: tl('خريطة التردّدات'),
        child: CustomPaint(
          size: Size(c.maxWidth, layout.lanes * (laneH + 3) + axisH),
          painter: _OverviewPainter(
            layout: layout,
            states: {for (final b in layout.bars) b.radio: barStateOf(b.radio, report)},
            laneH: laneH,
            scaler: scaler,
            // إعادة الرسم مع تبدّل الوضع الليليّ والنمط — الألوان تُقرأ من اللوحة عند الرسم
            paletteKey: Object.hash(AppColors.surface, AppColors.textMid, AppColors.border),
          ),
        ),
      );
    });
  }
}

class _OverviewPainter extends CustomPainter {
  _OverviewPainter({required this.layout, required this.states, required this.laneH, required this.scaler, required this.paletteKey});

  final SpectrumChartLayout layout;
  final Map<SpectrumRadio, SpectrumBarState> states;
  final double laneH;
  final TextScaler scaler;
  final int paletteKey;

  @override
  void paint(Canvas canvas, Size size) {
    if (layout.width <= 0) return;
    final lanesH = layout.lanes * (laneH + 3);
    final axisY = lanesH + 1;
    final line = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, axisY), Offset(layout.width, axisY), line);
    final style = AppType.micro(color: AppColors.textLow).copyWith(fontFeatures: _tabular);
    final step = tickStep(layout.scale);
    var last = double.negativeInfinity;
    for (var f = (layout.lowMhz / step).ceil() * step; f <= layout.highMhz; f += step) {
      final x = layout.xOf(f);
      final t = _measure('${f.round()}', style, scaler);
      final left = (x - t.width / 2).clamp(0, math.max(0, layout.width - t.width)).toDouble();
      if (left < last + 8) continue;
      canvas.drawLine(Offset(x, axisY), Offset(x, axisY + 3), line);
      t.paint(canvas, Offset(left, axisY + 4));
      last = left + t.width;
    }
    // السليم أوّلاً ثمّ المتلاصق ثمّ المتشابك — الأهمّ يُرسم فوق
    final order = [...layout.bars]..sort((a, b) => (states[a.radio]?.index ?? 0).compareTo(states[b.radio]?.index ?? 0));
    for (final b in order) {
      final st = states[b.radio] ?? SpectrumBarState.clear;
      final (soft, strong, edge, _) = barColors(st);
      final top = b.lane * (laneH + 3);
      final full = RRect.fromLTRBR(b.x0, top, math.max(b.x1, b.x0 + 3), top + laneH, const Radius.circular(3));
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = edge;
      canvas.drawRRect(full, Paint()..color = soft);
      if (b.coreX0 > b.x0 + 0.5 || b.coreX1 < b.x1 - 0.5) {
        // اتّجاه الامتداد مجهول: أوسع الاحتمال بلا حدّ، والحتميّ داخله أغمق بحدّه
        final core = RRect.fromLTRBR(b.coreX0, top, math.max(b.coreX1, b.coreX0 + 3), top + laneH, const Radius.circular(3));
        canvas.drawRRect(core, Paint()..color = strong);
        canvas.drawRRect(core.deflate(0.5), stroke);
      } else {
        canvas.drawRRect(full.deflate(0.5), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_OverviewPainter old) =>
      old.layout != layout || old.laneH != laneH || old.paletteKey != paletteKey || old.scaler != scaler || !_same(old.states, states);

  static bool _same(Map<SpectrumRadio, SpectrumBarState> a, Map<SpectrumRadio, SpectrumBarState> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }
}

// ═══════════════════════════════ التكبير ═══════════════════════════════

/// مجموعةٌ متشابكة مكبَّرة: صفٌّ لكلّ راديو — اسمه كاملاً وتردّده، وتحته نطاقه على محورٍ يشترك فيه الجميع؛ فيُرى بالعين من
/// يغطّي من. وتحت الصفوف حوافّ النطاقات أرقاماً.
class SpectrumCloseUp extends StatelessWidget {
  const SpectrumCloseUp({super.key, required this.radios, required this.report});

  /// راديوات المجموعة (بنطاقها).
  final List<SpectrumRadio> radios;
  final SpectrumReport report;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final sorted = [...radios]..sort((a, b) {
        final c = a.band.lowMhz.compareTo(b.band.lowMhz);
        return c != 0 ? c : b.band.widthMhz.compareTo(a.band.widthMhz);
      });
    return LayoutBuilder(builder: (context, c) {
      // مسارٌ لكلّ راديو: الصفّ هو المسار، فلا حاجة لتوزيع المسارات
      final layout = layoutSpectrum(sorted, width: c.maxWidth, padMhz: 5);
      final tick = AppType.micro(color: AppColors.textLow).copyWith(fontFeatures: _tabular);
      // حوافّ النطاقات المؤكَّدة أرقاماً — ما يتزاحم منها يُترك
      final edges = <double>{for (final r in sorted) ...[r.band.coreLow, r.band.coreHigh]}.toList()..sort();
      final labels = <Widget>[];
      var last = double.negativeInfinity;
      var tickH = 0.0;
      for (final e in edges) {
        final text = e == e.roundToDouble() ? '${e.round()}' : e.toStringAsFixed(1);
        final t = _measure(text, tick, scaler);
        final left = (layout.xOf(e) - t.width / 2).clamp(0, math.max(0, c.maxWidth - t.width)).toDouble();
        if (left < last + 6) continue;
        labels.add(Positioned(left: left, top: 0, child: Text(text, textDirection: TextDirection.ltr, style: tick)));
        last = left + t.width;
        tickH = math.max(tickH, t.height);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (final r in sorted) ...[
          _CloseUpRow(radio: r, state: barStateOf(r, report), layout: layout),
          const SizedBox(height: Sp.sm),
        ],
        SizedBox(height: tickH, child: Stack(clipBehavior: Clip.none, children: labels)),
      ]);
    });
  }
}

class _CloseUpRow extends StatelessWidget {
  const _CloseUpRow({required this.radio, required this.state, required this.layout});
  final SpectrumRadio radio;
  final SpectrumBarState state;
  final SpectrumChartLayout layout;

  @override
  Widget build(BuildContext context) {
    final b = radio.band;
    final (soft, strong, edge, ink) = barColors(state);
    final x0 = layout.xOf(b.lowMhz);
    final x1 = layout.xOf(b.highMhz);
    final c0 = layout.xOf(b.coreLow);
    final c1 = layout.xOf(b.coreHigh);
    BoxDecoration box(Color fill, {bool border = true}) => BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(R.check),
          border: border ? Border.all(color: edge) : null,
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // الاسم كاملاً حتى سطرين — والتردّد بجانبه لا يُسحق
        Expanded(child: Text(radio.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi))),
        const SizedBox(width: Sp.sm),
        Text(iso('${b.controlMhz} / ${b.widthMhz}'), style: AppType.bodyBold(color: ink).copyWith(fontFeatures: _tabular)),
      ]),
      const SizedBox(height: 3),
      SizedBox(
        height: 14,
        child: Stack(children: [
          Positioned.fill(
              child: DecoratedBox(decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.check)))),
          if (b.exact)
            Positioned(left: x0, width: math.max(x1 - x0, 3), top: 0, bottom: 0, child: DecoratedBox(decoration: box(strong)))
          else ...[
            // اتّجاه الامتداد مجهول: أوسع الاحتمال باهتاً بلا حدّ، والحتميّ داخله بحدّه
            Positioned(left: x0, width: math.max(x1 - x0, 3), top: 0, bottom: 0, child: DecoratedBox(decoration: box(soft, border: false))),
            Positioned(left: c0, width: math.max(c1 - c0, 3), top: 0, bottom: 0, child: DecoratedBox(decoration: box(strong))),
          ],
        ]),
      ),
    ]);
  }
}
