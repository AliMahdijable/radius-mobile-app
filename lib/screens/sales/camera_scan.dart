import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

// ══════════════════════════════════════════════════════════════════════
// «المسح بالكاميرا» في المبيعات (٢٠ ديسمبر — المرحلة ٢؛ المالك: «بحث عن مادة بواسطة QR، إضافة مادة بواسطة QR، بيع مادة بواسطة QR
// مباشر»): الهاتف يقرأ الباركود أو QR بكاميرته ⇒ الكود نفسه يذهب لمسار قارئ الباركود (نتيجة المسح، أو سطر البيع، أو خانة الكود).
// الهاتف والآيفون وحدهما — الحاسبة بقارئ USB، وويندوز بلا الحزمة. شاشةٌ سوداء وإطارٌ أبيض فوق الصورة الحيّة في الوضعين (ألوانٌ خام
// مستثناة بسببها).
// ══════════════════════════════════════════════════════════════════════

class CameraScan {
  CameraScan._();

  /// للاختبار: إظهار الزرّ بلا كاميرا.
  @visibleForTesting
  static bool? debugAvailable;

  /// للاختبار: كودٌ بدل الكاميرا.
  @visibleForTesting
  static Future<String?> Function(BuildContext context)? debugOpen;

  /// للاختبار واللقطات: ما يُرسم مكان الصورة الحيّة (لا كاميرا في الاختبار).
  @visibleForTesting
  static Widget? debugPreview;

  /// للّقطات: الشاشة نفسها.
  @visibleForTesting
  static Widget debugScreen() => const _CameraScanScreen();

  static bool get available => debugAvailable ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  /// يفتح الكاميرا ⇒ أوّل كودٍ تقرؤه، أو null حين يُغلق.
  static Future<String?> open(BuildContext context) {
    final o = debugOpen;
    if (o != null) return o(context);
    return Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _CameraScanScreen()),
    );
  }
}

class _CameraScanScreen extends StatefulWidget {
  const _CameraScanScreen();

  @override
  State<_CameraScanScreen> createState() => _CameraScanScreenState();
}

class _CameraScanScreenState extends State<_CameraScanScreen> {
  static const _white = Color(0xFFFFFFFF);
  static const _black = Color(0xFF000000);
  static const _shade = Color(0x99000000);

  late final _ctrl = MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates, autoStart: CameraScan.debugPreview == null);
  bool _done = false;
  bool _torch = false;

  void _onDetect(BarcodeCapture c) {
    if (_done || !mounted) return;
    for (final b in c.barcodes) {
      final v = (b.rawValue ?? '').trim();
      if (v.isEmpty) continue;
      _done = true;
      unawaited(HapticFeedback.mediumImpact());
      Navigator.of(context).pop(v);
      return;
    }
  }

  @override
  void dispose() {
    unawaited(_ctrl.dispose());
    super.dispose();
  }

  Widget _error(MobileScannerException e) {
    final text = switch (e.errorCode) {
      MobileScannerErrorCode.permissionDenied => tl('اسمح للتطبيق باستعمال الكاميرا من إعدادات الهاتف ثمّ أعد المحاولة'),
      MobileScannerErrorCode.unsupported => tl('هذا الجهاز لا يدعم المسح بالكاميرا — استعمل قارئ باركود أو اكتب الكود'),
      _ => tl('تعذّر تشغيل الكاميرا — أغلق الشاشة وأعد المحاولة'),
    };
    return ColoredBox(
      color: _black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.huge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.cameraOff300, size: 40, color: _white),
              const SizedBox(height: Sp.md),
              Text(text, textAlign: TextAlign.center, style: AppType.label(color: _white).copyWith(height: 1.6)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraScan.debugPreview ?? MobileScanner(controller: _ctrl, onDetect: _onDetect, errorBuilder: (_, e) => _error(e)),
          IgnorePointer(
            child: Center(
              child: Container(
                key: const ValueKey('camera-scan-frame'),
                width: 270,
                height: 180,
                decoration: BoxDecoration(
                  border: Border.all(color: _white, width: 2.5),
                  borderRadius: BorderRadius.circular(R.lg),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: tl('إغلاق'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(LucideIcons.x300, color: _white),
                      ),
                      Expanded(
                        child: Text(
                          tl('امسح الكود بالكاميرا'),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.label(color: _white).copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: tl('الإضاءة'),
                        onPressed: () {
                          unawaited(_ctrl.toggleTorch());
                          setState(() => _torch = !_torch);
                        },
                        icon: Icon(_torch ? LucideIcons.flashlightOff300 : LucideIcons.flashlight300, color: _white),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Container(
                  margin: const EdgeInsets.all(Sp.lg),
                  padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
                  decoration: BoxDecoration(color: _shade, borderRadius: BorderRadius.circular(R.md)),
                  child: Text(
                    tl('وجّه الكاميرا نحو الباركود أو QR — يُقرأ وحده'),
                    textAlign: TextAlign.center,
                    style: AppType.label(color: _white).copyWith(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// زرّ «امسح بالكاميرا» — يظهر حيث الكاميرا متاحة وحدها.
class CameraScanButton extends StatelessWidget {
  const CameraScanButton({super.key, required this.onCode, this.compact = false, this.enabled = true});

  final ValueChanged<String> onCode;

  /// مربّعٌ بأيقونةٍ وحدها (بجانب خانة) بدل زرٍّ باسمه.
  final bool compact;
  final bool enabled;

  Future<void> _go(BuildContext context) async {
    final c = await CameraScan.open(context);
    if (c != null && c.trim().isNotEmpty) onCode(c.trim());
  }

  @override
  Widget build(BuildContext context) {
    if (!CameraScan.available) return const SizedBox.shrink();
    final theme = Theme.of(context);
    if (compact) {
      return IconButton.outlined(
        tooltip: tl('امسح بالكاميرا'),
        onPressed: enabled ? () => _go(context) : null,
        style: IconButton.styleFrom(minimumSize: const Size(50, 50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg))),
        icon: const Icon(LucideIcons.camera300, size: 18),
      );
    }
    return TextButton.icon(
      onPressed: enabled ? () => _go(context) : null,
      style: TextButton.styleFrom(
        foregroundColor: theme.colorScheme.primary,
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
        minimumSize: const Size(0, 34),
      ),
      icon: const Icon(LucideIcons.camera300, size: 16),
      label: Text(tl('امسح بالكاميرا'), style: AppType.label().copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
    );
  }
}
