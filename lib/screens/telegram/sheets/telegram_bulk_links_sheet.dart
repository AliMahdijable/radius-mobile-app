import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/telegram_api.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// telegramBulkLinksSheet — إرسال رابط الربط لكل مشترك عبر واتساب.
/// Dry-run أوّلاً (يعرض عدد المؤهّلين)، ثم confirm للإرسال الفعلي.
Future<void> showTelegramBulkLinksSheet(
  BuildContext context, {
  required String adminId,
  required VoidCallback onDone,
}) {
  return showAppSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _BulkSheet(adminId: adminId, onDone: onDone),
  );
}

class _BulkSheet extends StatefulWidget {
  const _BulkSheet({required this.adminId, required this.onDone});
  final String adminId;
  final VoidCallback onDone;

  @override
  State<_BulkSheet> createState() => _BulkSheetState();
}

class _BulkSheetState extends State<_BulkSheet> {
  BroadcastLinksPreview? _preview;
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  Future<void> _loadPreview() async {
    setState(() => _loading = true);
    final p = await TelegramApi.previewBroadcastLinks(widget.adminId);
    if (!mounted) return;
    setState(() {
      _preview = p;
      _loading = false;
    });
  }

  Future<void> _send() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('تأكيد الإرسال'),
            style: TextStyle(
                fontFamily: AppType.family, fontWeight: FontWeight.w700)),
        content: Text(
            tl('سيُدرَج {0} رسالة في طابور واتساب. الإرسال يحترم حدود الإرسال.', [_preview!.eligible]),
            style: TextStyle(fontFamily: AppType.family, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tl('إلغاء'),
                style: TextStyle(fontFamily: AppType.family)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.warning),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('أرسل الآن'),
                style: TextStyle(
                    fontFamily: AppType.family, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _sending = true);
    final res = await TelegramApi.sendBroadcastLinks(widget.adminId);
    if (!mounted) return;
    setState(() => _sending = false);
    if (res.ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('أُدرج {0} رسالة في طابور واتساب', [res.enqueued]),
            style: TextStyle(fontFamily: AppType.family)),
        backgroundColor: AppColors.brand,
        behavior: SnackBarBehavior.floating,
      ));
      widget.onDone();
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(res.message ?? tl('فشل الإرسال'),
            style: TextStyle(fontFamily: AppType.family)),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.megaphone300,
        title: tl('بث روابط جماعي'),
        subtitle: tl('إرسال روابط الربط لكل مَن لم يرتبط بعد'),
        tint: AppColors.warningFill,
        tintBg: AppColors.warningSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        children: [
          const SizedBox(height: 20),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: CircularProgressIndicator(),
            )
          else if (_preview == null)
            Text(tl('تعذّر جلب المعاينة'),
                style: TextStyle(
                  fontFamily: AppType.family,
                  color: AppColors.error,
                ))
          else
            _previewCard(_preview!),
          const SizedBox(height: 16),
          if (_preview != null && _preview!.eligible > 0)
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5, color: AppColors.onBrand))
                    : const Icon(LucideIcons.send300, size: 16),
                label: Text(tl('أرسل لـ{0} مشترك', [_preview!.eligible]),
                    style: TextStyle(
                      fontFamily: AppType.family,
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                    )),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.warning,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(R.md)),
                ),
              ),
            )
          else if (_preview != null)
            Text(tl('لا يوجد مشتركون مؤهّلون'),
                style: TextStyle(
                  fontFamily: AppType.family,
                  color: AppColors.textMid,
                  fontSize: 12.5,
                  height: 1.4,
                )),
        ],
      ),
    );
  }

  Widget _previewCard(BroadcastLinksPreview p) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(tl('إجمالي المشتركين'), p.totalSubs, AppColors.textHi),
          const SizedBox(height: 6),
          _row(tl('مربوطون سلفاً'), p.alreadyBound, AppColors.textMid),
          const SizedBox(height: 6),
          _row(tl('بلا واتساب (QR فقط)'), p.skippedNoPhone, AppColors.error),
          const Divider(height: 16),
          _row(tl('مؤهّلون للإرسال'), p.eligible, AppColors.success, bold: true),
        ],
      ),
    );
  }

  Widget _row(String label, int n, Color color, {bool bold = false}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: bold ? 13 : 12,
              height: bold ? 1.35 : 1.4,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
              color: AppColors.textMid,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text('$n',
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: bold ? 15 : 13,
              height: bold ? 1.2 : 1.35,
              fontWeight: FontWeight.w700,
              color: color,
            )),
      ],
    );
  }
}
