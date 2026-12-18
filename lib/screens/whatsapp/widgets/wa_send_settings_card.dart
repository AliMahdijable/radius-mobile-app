import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/wa_send_settings_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../wa_send_settings_sheet.dart';

/// بطاقة «إعدادات الإرسال» بصفحة الواتساب (١٥ ديسمبر — server/waSendPrefs.js): حدّ اليوم للأرقام الجديدة وما أُرسل وما بقي،
/// «تلقائي» أو «مخصّص»، والمؤشّر، والفرامل إن وقعت — و«تعديل» يفتح الورقة. لا تظهر حين «الإرسال الذكي» مطفأ لهذا الحساب أو
/// الخادم أقدم أو تعذّرت القراءة. الموظّف بلا «ربط الواتساب» يراها مقفلةً بمكانها (الورقة للعرض وحده).
class WaSendSettingsCard extends StatefulWidget {
  const WaSendSettingsCard({super.key});

  @override
  State<WaSendSettingsCard> createState() => _WaSendSettingsCardState();
}

class _WaSendSettingsCardState extends State<WaSendSettingsCard> {
  WaSendSettings? _s;

  /// بلا «ربط الواتساب»، أو الصفحة ترسل من واتساب صفحةٍ أخرى (إعدادات ذلك الرقم تُضبط من صفحته).
  bool get _locked => (Perms.isEmployee && !Perms.has('whatsapp.connect')) || (_s?.shared ?? false);

  @override
  void initState() {
    super.initState();
    WaSendSettingsApi.load().then((s) {
      if (mounted && s != null && s.smart) setState(() => _s = s);
    });
  }

  Future<void> _open() async {
    final s = _s;
    if (s == null) return;
    final r = await showWaSendSettingsSheet(context, s);
    if (!mounted) return;
    if (r != null) {
      setState(() => _s = r);
    } else {
      final fresh = await WaSendSettingsApi.load();
      if (mounted && fresh != null && fresh.smart) setState(() => _s = fresh);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _s;
    if (s == null) return const SizedBox.shrink();
    final dot = switch (s.riskLevel) { 'red' => AppColors.error, 'yellow' => AppColors.warning, _ => AppColors.success };
    return Container(
      key: const ValueKey('wa-send-card'),
      margin: const EdgeInsets.only(top: Sp.md),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(_locked ? LucideIcons.lock300 : LucideIcons.gauge300, size: 18, color: _locked ? AppColors.textLow : AppColors.channelWhatsApp),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('إعدادات الإرسال'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi))),
          if (s.riskMode?.on == true)
            Container(
              key: const ValueKey('wa-send-card-risk'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xxs),
              decoration: BoxDecoration(color: AppColors.dangerSoftBg, borderRadius: BorderRadius.circular(R.pill)),
              child: Text(tl('وضع المخاطرة'), style: AppType.micro(color: AppColors.dangerOnSoft)),
            )
          else
            Container(
              key: ValueKey('wa-send-card-mode-${s.custom ? 'custom' : 'auto'}'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xxs),
              decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.pill)),
              child: Text(s.custom ? tl('مخصّص') : tl('تلقائي'), style: AppType.micro(color: AppColors.brandOnSoft)),
            ),
        ]),
        const SizedBox(height: Sp.sm),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(key: ValueKey('wa-send-card-dot-${s.riskLevel}'), width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              tl('حدّ اليوم للأرقام الجديدة {0} — أُرسل {1} والباقي {2}', ['${s.effCap}', '${s.used}', '${s.left}']),
              key: const ValueKey('wa-send-card-line'),
              // سطران بالعرض المعتاد؛ ثلاثةٌ تكفي ٣٢٠ × ١٫٢ بلا قصّ (flex_text_guard)
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppType.body(color: AppColors.textBody).copyWith(height: 1.5),
            ),
          ),
        ]),
        if (s.braked) ...[
          const SizedBox(height: Sp.xs),
          Text(
            tl('متوقّف للأرقام الجديدة حتى {0} — نبّه واتساب رقمك', [TimeOfDay.fromDateTime(s.brakeUntil!).format(context)]),
            style: AppType.micro(color: AppColors.dangerOnSoft).copyWith(height: 1.5),
          ),
        ],
        if (!s.shared && s.numberPages > 1) ...[
          const SizedBox(height: Sp.xs),
          Text(
            tl('هذا الرقم على {0} — «أُرسل اليوم» والحدّ يُعدّان للرقم كلّه', [waSendPagesLabel(s.numberPages)]),
            key: const ValueKey('wa-send-card-number'),
            style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5),
          ),
        ],
        if (s.shared) ...[
          const SizedBox(height: Sp.xs),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.link2300, size: 14, color: AppColors.textMid)),
            const SizedBox(width: Sp.xs),
            Expanded(
              child: Text(
                tl('ترسل هذه الصفحة من واتساب صفحةٍ أخرى — هذه إعدادات ذلك الرقم، وتُضبط من صفحته'),
                key: const ValueKey('wa-send-card-shared'),
                style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5),
              ),
            ),
          ]),
        ],
        const SizedBox(height: Sp.sm),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton.icon(
            key: const ValueKey('wa-send-card-edit'),
            onPressed: _open,
            icon: Icon(_locked ? LucideIcons.eye300 : LucideIcons.slidersHorizontal300, size: 16),
            label: Text(_locked ? tl('عرض') : tl('تعديل')),
          ),
        ),
      ]),
    );
  }
}
