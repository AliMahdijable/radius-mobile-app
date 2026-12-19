import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/whatsapp_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// «الصفحة التابعة تتبع الرئيسيّة» (١٩ ديسمبر ٢٠٢٦ — المالك: «تقول له إنه صفحتك تابعة واتسابه، لو تربط واتساب مستقل»): صفحةٌ تتبع
/// واتساب صفحةٍ أخرى ⇒ قوالبها ورسائلها المجدولة وإعدادات واتسابها نسخةٌ من تلك الصفحة (الخادم يزامنها ويرفض تعديلها هنا
/// بـ409 WA_SHARED_SETTINGS) — هذا السطر يقولها قبل أن يحاول، بأعلى القوالب والرسائل المجدولة. صفحةٌ لا تتبع أحداً ⇒ لا شيء.
/// حال الاتّصال بلا live (لا إعادة ربطٍ من هذه الشاشات)؛ [load] للفحص.
class WaFollowNotice extends StatefulWidget {
  const WaFollowNotice({super.key, this.load});

  final Future<WhatsConnectionStatus?> Function()? load;

  @override
  State<WaFollowNotice> createState() => _WaFollowNoticeState();
}

class _WaFollowNoticeState extends State<WaFollowNotice> {
  String? _host;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    WhatsConnectionStatus? s;
    try {
      s = await (widget.load ?? WhatsAppApi.connectionStatus)();
    } catch (_) {
      s = null; // سطرٌ توضيحيّ — تعذّره لا يُظهر شيئاً (والخادم يرفض التعديل بنصّه)
    }
    if (!mounted || s == null || !s.shared) return;
    setState(() => _host = s!.sharedHostUsername ?? s.sharedHostId);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final host = _host;
    if (host == null || host.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('wa-follow-notice'),
      margin: const EdgeInsets.only(bottom: Sp.md),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.link2300, size: 16, color: AppColors.textMid)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(
            tl('هذه الصفحة تتبع واتساب «{0}»: القوالب والرسائل المجدولة وإعدادات الواتساب تُعدَّل من تلك الصفحة وتسري هنا على مشتركيك باسمك ومعلوماتك. لتعدّلها هنا: «اربط واتساب مستقلّ» من بطاقة «واتساب واحد لكلّ صفحاتك».',
                [iso(host)]),
            style: AppType.micro(color: AppColors.textBody).copyWith(height: 1.6),
          ),
        ),
      ]),
    );
  }
}
