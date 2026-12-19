import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/util/bidi.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';

// «ملصق المادّة» (١٩ ديسمبر): المعاينة كما يُطبع — ورقٌ أبيض وحبرٌ أسود في الوضعين (الفاتح والداكن)، والباركود أو QR يُقرأ بالقارئ
// والكاميرا كالورق المطبوع. ملفٌّ مستقلّ لأنّ ألوانه الخام مستثناةٌ بسببها (no_raw_colors_test).

/// معاينة الملصق كما يُطبع: ورقةٌ بيضاء (في الوضعين) بالاسم والسعر والباركود أو QR والكود.
class SaleLabelPreview extends StatelessWidget {
  const SaleLabelPreview({super.key, required this.name, required this.code, required this.qr, this.price, this.shop});
  final String name;
  final String code;
  final String? price;
  final String? shop;
  final bool qr;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF111111);
    return Center(
      child: Container(
        key: const ValueKey('sales-label-preview'),
        width: 300,
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFFFF),
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(iso(name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.label(color: ink).copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                if (shop != null) ...[
                  const SizedBox(width: Sp.sm),
                  Text(iso(shop!), style: AppType.micro(color: const Color(0xFF666666))),
                ],
              ],
            ),
            if (price != null)
              Text(price!,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.end,
                  style: AppType.label(color: ink).copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: Sp.x6),
            SizedBox(
              height: 56,
              child: qr
                  ? Center(child: QrImageView(data: code, size: 56, padding: EdgeInsets.zero))
                  : CustomPaint(painter: _LabelBarsPainter(code, ink)),
            ),
            const SizedBox(height: Sp.xs),
            Text(code,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: AppType.micro(color: ink).copyWith(letterSpacing: 0.8)),
          ],
        ),
      ),
    );
  }
}

class _LabelBarsPainter extends CustomPainter {
  _LabelBarsPainter(this.code, this.color);
  final String code;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    try {
      for (final e in Barcode.code128().make(code, width: size.width, height: size.height, drawText: false)) {
        if (e is BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), p);
      }
    } catch (_) {
      // كودٌ لا يحمله Code128 — المعاينة تعرض QR بدله ([LabelPrint.kindOf])
    }
  }

  @override
  bool shouldRepaint(covariant _LabelBarsPainter old) => old.code != code || old.color != color;
}

