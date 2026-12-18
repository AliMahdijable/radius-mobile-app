import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../theme/typography.dart';

/// Brand badge — تصميم قريب من هويّة كل براند بدون نسخ اللوقو الفعلي.
///
/// **الآمن قانونياً**:
/// - الحرف الواحد (M/U/R) ليس trademark
/// - الألوان بحدّ ذاتها ليست trademark
/// - الأشكال الهندسيّة العامّة (شرائط، دوائر) generic
///
/// **الخطر**: نسخ الـwordmark الكامل ("MIKROTIK"/"UBIQUITI") أو استعمال
/// نفس الـfont الرسمي أو نفس التركيب الدقيق. نتجنّب كل هذا.
///
/// **الاستراتيجيّة لكل براند**:
/// - Mikrotik  → حرف M عريض + شريط أحمر (يوحي بالبراند بدون نسخ الـwordmark)
/// - Ubiquiti  → حرف U عريض داخل حلقة (نمط مينيمالي مثل هويّتهم)
/// - Mimosa    → حرف M مع نقطة (mimosa = زهرة، نقطة توحي بذلك)
/// - Cisco     → أعمدة رأسيّة متدرّجة (توحي بجسر الشبكة)
/// - Roji      → حرف R نظيف
/// - VSOL      → حرف V (‏OLT)
/// - BDCOM     → حرف B · HSGQ → حرف H · C-Data → حرف C (أولتيات — ١ نوفمبر: «يظهر شعار الجهاز» ولو كان طرازه مجهولاً)
/// - Other     → 3 نقاط generic
class BrandBadge extends StatelessWidget {
  final String brand;
  final double size;

  const BrandBadge({
    super.key,
    required this.brand,
    this.size = 44,
  });

  static const _brands = {
    'mikrotik': (color: Color(0xFF293251), accent: Color(0xFF3D4A73)),
    'ubnt': (color: Color(0xFF0559C9), accent: Color(0xFF0074E8)),
    'mimosa': (color: Color(0xFFEA580C), accent: Color(0xFFF97316)),
    'cisco': (color: Color(0xFF049FD9), accent: Color(0xFF00BCEB)),
    'ruijie': (color: Color(0xFF5B4CDB), accent: Color(0xFF7B6EE8)),
    'vsol': (color: Color(0xFF0F766E), accent: Color(0xFF14B8A6)),
    'bdcom': (color: Color(0xFF0B5CAB), accent: Color(0xFF2F80D1)),
    'hsgq': (color: Color(0xFF155E75), accent: Color(0xFF0E7490)),
    'cdata': (color: Color(0xFF86198F), accent: Color(0xFFA21CAF)),
    'huawei': (color: Color(0xFFB91C1C), accent: Color(0xFFDC2626)),
    'other': (color: Color(0xFF4B5563), accent: Color(0xFF6B7280)),
  };

  @override
  Widget build(BuildContext context) {
    final info = _brands[brand] ?? _brands['other']!;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [info.color, info.accent],
        ),
        borderRadius: BorderRadius.circular(size * 0.22),
        boxShadow: [
          BoxShadow(
            color: info.color.withValues(alpha: 0.28),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _BrandGlyphPainter(brand: brand),
      ),
    );
  }

  /// اللون الأساسي للـbrand — للاستعمال في أماكن أخرى (chips, borders)
  static Color colorFor(String brand) {
    return _brands[brand]?.color ?? _brands['other']!.color;
  }
}

// ═══════════════════════════════════════════════════════════
// Custom painters — رسم بحروف + عناصر تصميم لكل براند
// ═══════════════════════════════════════════════════════════

class _BrandGlyphPainter extends CustomPainter {
  final String brand;
  const _BrandGlyphPainter({required this.brand});

  @override
  void paint(Canvas canvas, Size size) {
    switch (brand) {
      case 'mikrotik':
        _paintMikrotik(canvas, size);
        break;
      case 'ubnt':
        _paintUbnt(canvas, size);
        break;
      case 'mimosa':
        _paintMimosa(canvas, size);
        break;
      case 'cisco':
        _paintCisco(canvas, size);
        break;
      case 'ruijie':
        _paintLetter(canvas, size, 'R');
        break;
      case 'vsol':
        _paintLetter(canvas, size, 'V');
        break;
      case 'bdcom':
        _paintLetter(canvas, size, 'B');
        break;
      case 'hsgq':
        _paintLetter(canvas, size, 'H');
        break;
      case 'cdata':
        _paintLetter(canvas, size, 'C');
        break;
      case 'huawei':
        _paintLetter(canvas, size, 'HW', sizeFactor: 0.42);
        break;
      default:
        _paintOther(canvas, size);
    }
  }

  /// كتابة حرف مركزي (helper مشترك)
  void _paintLetter(Canvas canvas, Size size, String letter,
      {Color color = Colors.white, double sizeFactor = 0.55}) {
    final tp = TextPainter(
      text: TextSpan(
        text: letter,
        // خطّ التطبيق نفسه (المضمَّن) — لا خطّ المنصّة الافتراضيّ، فيتطابق الحرف على كلّ جهاز.
        style: TextStyle(
          fontFamily: AppType.family,
          color: color,
          fontSize: size.width * sizeFactor,
          fontWeight: FontWeight.w700,
          letterSpacing: -1,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();
    tp.paint(
        canvas,
        Offset(
          (size.width - tp.width) / 2,
          (size.height - tp.height) / 2,
        ));
  }

  /// Mikrotik: M عريض بس (المستخدم فضّل بلا شريط أحمر — أنظف).
  void _paintMikrotik(Canvas canvas, Size size) {
    _paintLetter(canvas, size, 'M', sizeFactor: 0.62);
  }

  /// UBNT: حرف U داخل حلقة رفيعة (نمط مينيمالي).
  void _paintUbnt(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final ring = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.05;
    canvas.drawCircle(Offset(w / 2, h / 2), w * 0.38, ring);
    _paintLetter(canvas, size, 'U', sizeFactor: 0.52);
  }

  /// Mimosa: حرف M + نقطة (mimosa = زهرة، النقطة تُلمّح بذلك).
  void _paintMimosa(Canvas canvas, Size size) {
    _paintLetter(canvas, size, 'M', sizeFactor: 0.55);
    // نقطة صغيرة أعلى-يمين للتمييز
    final dot = Paint()..color = Colors.white;
    canvas.drawCircle(
      Offset(size.width * 0.78, size.height * 0.24),
      size.width * 0.07,
      dot,
    );
  }

  /// Cisco: 5 أعمدة رأسيّة متدرّجة (توحي بجسر — بدون نسخ اللوقو الأصلي).
  void _paintCisco(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final baseY = h * 0.78;
    final barWidth = w * 0.08;
    final gap = w * 0.05;
    final startX = w * 0.5 - (barWidth * 5 + gap * 4) / 2;
    // أعمدة بارتفاع متدرّج: قصير-متوسّط-عالي-متوسّط-قصير (bell curve بسيط)
    final heights = <double>[
      h * 0.28,
      h * 0.42,
      h * 0.52,
      h * 0.42,
      h * 0.28,
    ];
    final paint = Paint()..color = Colors.white;
    for (int i = 0; i < 5; i++) {
      final x = startX + i * (barWidth + gap);
      final rect = Rect.fromLTRB(x, baseY - heights[i], x + barWidth, baseY);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth * 0.3)),
        paint,
      );
    }
  }

  /// Other: 3 نقاط أفقيّة generic device.
  void _paintOther(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..color = Colors.white;
    for (int i = 0; i < 3; i++) {
      canvas.drawCircle(
        Offset(w * (0.30 + i * 0.20), h * 0.50),
        w * 0.06,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BrandGlyphPainter old) => old.brand != brand;
}

// ═══════════════════════════════════════════════════════════
// Type icon (لم يتغيّر)
// ═══════════════════════════════════════════════════════════

class TypeIcon extends StatelessWidget {
  final String type;
  final double size;
  final Color color;

  const TypeIcon({
    super.key,
    required this.type,
    this.size = 14,
    this.color = Colors.white,
  });

  static IconData iconFor(String type) {
    return switch (type) {
      'link' => LucideIcons.satellite300,
      'switch' => LucideIcons.network300,
      'sector' => LucideIcons.radioTower300,
      'router' => LucideIcons.router300,
      'ap' => LucideIcons.wifi300,
      'camera' => LucideIcons.video300,
      _ => LucideIcons.circuitBoard300,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Icon(iconFor(type), size: size, color: color);
  }
}
