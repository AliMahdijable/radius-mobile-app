import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/whatsapp_api.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// رسالةٌ يختارها الوكيل من «إرسال رسالة واتساب» بكرت المشترك.
@immutable
class WaMessageKind {
  const WaMessageKind(this.template, this.label, this.icon, {String? intent}) : intent = intent ?? template;

  /// نوع القالب كما يحفظه محرّر القوالب.
  final String template;

  final String label;
  final IconData icon;

  /// نوع الرسالة بالسجلّ والمستثنين — «إشعار التمديد» قالبه 'renewal' ورسالته extension_notice كإرسال الخادم بعد التمديد.
  final String intent;
}

/// «إرسال رسالة واتساب» (المالك ٣٠ نوفمبر: «بزر إرسال المعلومات نغيره نسميه مثل إرسال رسالة واتساب. ويختار الوكيل الرسالة اللي يريدها،
/// مثل رسالة تفعيل، رسالة تذكير دين، رسالة تمديد، رسالة انتهاء… الواتساب ينفصل فيريد… يدز له يدوي»): كلّ رسالةٍ بقالب الوكيل نفسه وأسمائه
/// في «قوالب الواتساب»، ومعلومات المشترك الحاليّة.
List<WaMessageKind> get kWaMessageKinds => _kWaMessageKindsTl.value;
final _kWaMessageKindsTl = TlMemo(() => <WaMessageKind>[
  WaMessageKind('subscriber_info', tl('معلومات المشترك'), LucideIcons.info300),
  WaMessageKind('activation_notice', tl('إشعار التفعيل'), LucideIcons.zap300),
  WaMessageKind('renewal', tl('إشعار التمديد'), LucideIcons.calendarPlus300, intent: 'extension_notice'),
  WaMessageKind('debt_reminder', tl('تذكير الدين'), LucideIcons.bellRing300),
  WaMessageKind('expiry_warning', tl('تذكير قرب الانتهاء'), LucideIcons.alarmClock300),
  WaMessageKind('service_end', tl('إشعار الانتهاء'), LucideIcons.calendarX300),
]);

/// قائمة الرسائل لـ[sub] — المختارة تعود (ثمّ ورقة المعاينة: من واتسابك أو من واتساب الصفحة، و«أرسل إلى»)، أو null.
Future<WaMessageKind?> showWaMessagePicker(BuildContext context, Subscriber sub) {
  return showAppSheet<WaMessageKind>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _WaMessagePicker(sub: sub),
  );
}

class _WaMessagePicker extends StatefulWidget {
  const _WaMessagePicker({required this.sub});
  final Subscriber sub;

  @override
  State<_WaMessagePicker> createState() => _WaMessagePickerState();
}

class _WaMessagePickerState extends State<_WaMessagePicker> {
  /// قوالب شركة المشترك من الخادم الآن — null: قيد القراءة أو تعذّرت (كلّ رسالةٍ متاحة، والإرسال يقول السبب إن لزم).
  List<WhatsTemplate>? _templates;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await CompanyRoute.pin(widget.sub.companyKey, () => WhatsAppApi.loadTemplates(refresh: true));
    if (!mounted) return;
    setState(() {
      _templates = t;
      _loading = false;
    });
  }

  /// لماذا لا تُرسل [k] الآن — null: متاحة.
  String? _blockOf(WaMessageKind k) {
    if (k.template == 'debt_reminder' && !widget.sub.hasDebt) return tl('ليس عليه دين');
    final list = _templates;
    if (list == null) return null;
    final rows = list.where((t) => t.templateType == k.template).toList();
    if (rows.isEmpty) return tl('لا قالب لها — أضفه من «قوالب الرسائل»');
    if (!rows.any((t) => t.isActive)) return tl('قالبها معطَّل — فعّله من «قوالب الرسائل»');
    return null;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.messageSquareText300,
        title: tl('إرسال رسالة واتساب'),
        subtitle: tl('اختر الرسالة — تظهر معاينتها قبل الإرسال'),
        subtitleMaxLines: 2,
        tint: AppColors.channelWhatsApp,
        tintBg: AppColors.channelWhatsApp.withValues(alpha: 0.12),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.sm),
              child: Row(
                key: const ValueKey('wa-picker-loading'),
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textMid),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(child: Text(tl('جارٍ قراءة قوالبك…'), style: AppType.muted())),
                ],
              ),
            ),
          for (var i = 0; i < kWaMessageKinds.length; i++) ...[
            if (i > 0) const SizedBox(height: Sp.sm),
            _KindRow(
              key: ValueKey('wa-kind-${kWaMessageKinds[i].template}'),
              kind: kWaMessageKinds[i],
              blocked: _blockOf(kWaMessageKinds[i]),
              onTap: () => Navigator.of(context).pop(kWaMessageKinds[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _KindRow extends StatelessWidget {
  const _KindRow({super.key, required this.kind, required this.blocked, required this.onTap});
  final WaMessageKind kind;
  final String? blocked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final off = blocked != null;
    final fg = off ? AppColors.textMid : AppColors.textHi;
    return Look.shadowed(radius: R.lg, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: off ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.lg)),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(kind.icon, size: 18, color: off ? AppColors.textMid : AppColors.channelWhatsApp),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(kind.label, style: AppType.bodyStrong(color: fg)),
                    if (off) ...[
                      const SizedBox(height: 2),
                      Text(blocked!, style: AppType.muted()),
                    ],
                  ],
                ),
              ),
              if (!off) Icon(tlChevronFwd, size: 16, color: AppColors.textMid),
            ],
          ),
        ),
      ),
    ));
  }
}
